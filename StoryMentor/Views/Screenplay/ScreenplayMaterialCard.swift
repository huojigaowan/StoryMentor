import AppKit
import CoreText
import SwiftUI

/// A 资料 card on the board is a few small cards, not one wall of text: the
/// first says what it is and its key line (主题's judgment, a person's name
/// and what they want, 情节's 主动机线); each section of the table with
/// something written gets a card of its own, its columns as small headings
/// over a few lines each. They fill the card's width in columns, as tall as
/// what they hold, and move, select and open together as the one entry.
/// The whole text stays in the table beside the board.
nonisolated struct ScreenplayMaterialCardLayout: Equatable {
    nonisolated struct Row: Equatable, Identifiable {
        nonisolated enum Role: Equatable { case title, headline, value, placeholder }
        var id: String
        var role: Role
        /// The column's name over its value; nil when the card's heading already says it.
        var label: String?
        var text: String
        var lines: Int
    }

    nonisolated struct Tile: Equatable, Identifiable {
        var id: String
        /// The section's name; the first card has the type tag instead.
        var heading: String?
        var isHead: Bool
        /// 十分法: each column's name beside its one line, as a numbered list.
        var labelsBeside: Bool
        var rows: [Row]
        /// In the card's own points.
        var frame: CGRect
    }

    var tiles: [Tile]
    var height: Double

    nonisolated enum Metrics {
        static let gap = 8.0
        /// The width one column of small cards needs; a wider card gets more columns.
        static let minimumTileWidth = 200.0
        static let paddingX = 10.0
        static let paddingY = 8.0
        static let tagSpacing = 4.0
        static let headingSpacing = 5.0
        static let rowSpacing = 6.0
        static let labelSpacing = 2.0
        static let besideLabelWidth = 32.0
        static let besideSpacing = 6.0
        /// Cards growing past this go on in a new column when they are first laid out.
        static let columnHeight = 2000.0
    }

    nonisolated enum Style {
        static let tag = InterfaceTextStyle.system(size: 10, weight: .semibold)
        static let title = InterfaceTextStyle.system(size: 15, weight: .bold)
        static let headline = InterfaceTextStyle.system(size: 13, weight: .medium)
        static let heading = InterfaceTextStyle.system(size: 12, weight: .bold)
        static let label = InterfaceTextStyle.system(size: 10, weight: .semibold)
        static let value = InterfaceTextStyle.system(size: 12)
        static let beside = InterfaceTextStyle.system(size: 10, weight: .semibold).monospacedDigit()

        static func of(_ role: Row.Role) -> InterfaceTextStyle {
            switch role {
            case .title: title
            case .headline: headline
            case .value, .placeholder: value
            }
        }
    }

    static let placeholder = "双击打开，在旁边填写"
}

nonisolated extension StoryPillar {
    /// The one column that says what this table is about, on its first card.
    var headline: String {
        switch self {
        case .theme: "主题"
        case .character: "想要什么"
        case .plot: "主动机线"
        }
    }
}

nonisolated extension InterfaceTypography {
    /// The author's interface type as the app's preferences hold it, for
    /// sizing cards outside a view.
    static var stored: InterfaceTypography {
        let defaults = UserDefaults.standard
        return InterfaceTypography(family: defaults.string(forKey: familyKey) ?? "",
                                   scale: defaults.object(forKey: scaleKey) as? Double ?? 1,
                                   boldText: defaults.bool(forKey: boldKey))
    }
}

@MainActor extension ScreenplayMaterialCardLayout {
    private struct CacheKey: Hashable {
        var title: String
        var body: String
        var area: String
        var width: Double
        var family: String
        var scale: Double
        var bold: Bool
    }

    /// The last layout of each card, and what it was made from.
    private static var cache: [UUID: (key: CacheKey, layout: ScreenplayMaterialCardLayout)] = [:]

    /// The small cards of this 资料 entry at this width. Every redraw of the
    /// board asks for each one; only a card whose words, width or type
    /// changed is measured again.
    static func make(_ beat: ScreenplayBeat, width: Double, typography: InterfaceTypography) -> Self {
        let key = CacheKey(title: beat.title, body: beat.body, area: beat.templateAreaRaw ?? "", width: width,
                           family: typography.family, scale: typography.effectiveScale, bold: typography.boldText)
        if let saved = cache[beat.id], saved.key == key { return saved.layout }
        let layout = build(beat, width: width, measure: Measure(typography: typography))
        if cache.count > 2000 { cache.removeAll(keepingCapacity: true) }
        cache[beat.id] = (key, layout)
        return layout
    }

    private static func build(_ beat: ScreenplayBeat, width: Double, measure: Measure) -> Self {
        let area = beat.templateArea
        let pillar = area?.pillar
        let form = pillar.map { StoryForm.parse(beat.body, as: $0) }
        let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)

        var head: [Row] = []
        // 主题 and 情节 are named for their type, which the tag already says.
        if pillar == nil || pillar == .character || (!title.isEmpty && title != pillar?.title) {
            head.append(Row(id: "title", role: title.isEmpty ? .placeholder : .title, label: nil,
                            text: title.isEmpty ? (pillar == .character ? "未命名人物" : "未命名资料") : title, lines: 2))
        }
        var sections: [Tile] = []
        if let pillar, let form {
            let key = form[pillar.headline].trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                head.append(Row(id: "headline", role: .headline,
                                label: pillar.headline == pillar.title ? nil : pillar.headline, text: key, lines: 4))
            }
            for section in pillar.sections {
                let filled = section.fields.filter { field in
                    field.label != pillar.headline
                        && !form[field.label].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                guard !filled.isEmpty else { continue }
                let beside = section.fields.allSatisfy { !$0.multiline }
                let rows = filled.map { field in
                    Row(id: field.label, role: .value, label: section.fields.count == 1 ? nil : field.label,
                        text: form[field.label].trimmingCharacters(in: .whitespacesAndNewlines),
                        lines: beside ? 1 : filled.count == 1 ? 5 : 3)
                }
                sections.append(Tile(id: section.title, heading: section.title, isHead: false,
                                     labelsBeside: beside, rows: rows, frame: .zero))
            }
            if form.hasRemainder {
                sections.append(Tile(id: StoryForm.remainderLabel, heading: StoryForm.remainderLabel, isHead: false,
                                     labelsBeside: false,
                                     rows: [Row(id: "remainder", role: .value, label: nil,
                                                text: form.remainder.trimmingCharacters(in: .whitespacesAndNewlines),
                                                lines: 4)],
                                     frame: .zero))
            }
            if key.isEmpty, sections.isEmpty {
                head.append(Row(id: "empty", role: .placeholder, label: nil, text: placeholder, lines: 2))
            }
        } else {
            let text = beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
            head.append(Row(id: "body", role: text.isEmpty ? .placeholder : .value, label: nil,
                            text: text.isEmpty ? placeholder : text, lines: 6))
        }

        let gap = Metrics.gap
        // No column is left empty: fewer sections than columns get wider cards.
        let columns = max(1, min(sections.count, Int((width + gap) / (Metrics.minimumTileWidth + gap))))
        let tileWidth = (width - gap * Double(columns - 1)) / Double(columns)
        var headTile = Tile(id: "head", heading: nil, isHead: true, labelsBeside: false, rows: head, frame: .zero)
        headTile.frame = CGRect(x: 0, y: 0, width: width, height: measure.height(of: headTile, width: width))
        var tiles = [headTile]
        var bottoms = Array(repeating: headTile.frame.maxY + gap, count: columns)
        var lastInColumn: [Int: Int] = [:]
        for var tile in sections {
            // The shortest column, the leftmost of equals: the sections keep their order.
            guard let column = bottoms.indices.min(by: { bottoms[$0] < bottoms[$1] }) else { break }
            tile.frame = CGRect(x: Double(column) * (tileWidth + gap), y: bottoms[column], width: tileWidth,
                                height: measure.height(of: tile, width: tileWidth))
            bottoms[column] = tile.frame.maxY + gap
            lastInColumn[column] = tiles.count
            tiles.append(tile)
        }
        let height = max(ScreenplayBeat.minHeight, (tiles.map(\.frame.maxY).max() ?? 0).rounded(.up))
        // Each column's last card reaches the bottom, so the entry is one
        // rectangle: no empty board inside it that a click would open.
        for index in lastInColumn.values.isEmpty ? [0] : Array(lastInColumn.values) {
            tiles[index].frame.size.height = height - tiles[index].frame.minY
        }
        return Self(tiles: tiles, height: height)
    }

    /// Text heights as the card will draw them: the same fonts, CJK fallback
    /// included, wrapped at the same width.
    @MainActor private struct Measure {
        let typography: InterfaceTypography

        func font(_ style: InterfaceTextStyle) -> NSFont {
            typography.nativeFont(size: style.size, weight: style.nativeWeight, monospaced: style.isMonospaced)
        }

        func height(of tile: Tile, width: Double) -> Double {
            let inner = max(1, width - Metrics.paddingX * 2)
            var total = Metrics.paddingY * 2
            var first = true
            func add(_ height: Double, after spacing: Double) {
                total += height + (first ? 0 : spacing)
                first = false
            }
            if tile.isHead { add(text("主题", Style.tag, width: inner, lines: 1), after: 0) }
            if let heading = tile.heading { add(text(heading, Style.heading, width: inner, lines: 1), after: 0) }
            for (index, row) in tile.rows.enumerated() {
                let spacing = index == 0 ? (tile.isHead ? Metrics.tagSpacing : Metrics.headingSpacing) : Metrics.rowSpacing
                add(self.row(row, beside: tile.labelsBeside, width: inner), after: spacing)
            }
            return total.rounded(.up)
        }

        func row(_ row: Row, beside: Bool, width: Double) -> Double {
            let style = Style.of(row.role)
            if beside, let label = row.label {
                let column = typography.pointSize(Metrics.besideLabelWidth)
                return max(text(label, Style.beside, width: column, lines: 1),
                           text(row.text, style, width: max(1, width - column - Metrics.besideSpacing), lines: row.lines))
            }
            let label = row.label.map { text($0, Style.label, width: width, lines: 1) + Metrics.labelSpacing } ?? 0
            return label + text(row.text, style, width: width, lines: row.lines)
        }

        /// The height of the first `lines` lines of `string` wrapped at `width`.
        func text(_ string: String, _ style: InterfaceTextStyle, width: Double, lines: Int) -> Double {
            let measured = NSAttributedString(string: string.isEmpty ? " " : string, attributes: [.font: font(style)])
            let setter = CTFramesetterCreateWithAttributedString(measured)
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
            guard let all = CTFrameGetLines(frame) as? [CTLine], !all.isEmpty else { return 0 }
            let count = min(all.count, max(1, lines))
            var origins = [CGPoint](repeating: .zero, count: count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: count), &origins)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(all[0], &ascent, nil, nil)
            let top = origins[0].y + ascent
            _ = CTLineGetTypographicBounds(all[count - 1], nil, &descent, &leading)
            return (top - (origins[count - 1].y - descent - leading)).rounded(.up)
        }
    }
}

// MARK: Sizing the cards on the plan

@MainActor extension ScreenplayMaterialCardLayout {
    /// Every 资料 card as tall as its small cards. With `pushing`, a card that
    /// grows into the cards under it moves them down by what it grew, so the
    /// column keeps its spacing; nothing moves up when it shrinks.
    static func fitting(_ plan: ScreenplayStoryPlan, typography: InterfaceTypography = .stored,
                        pushing: Bool = true) -> ScreenplayStoryPlan {
        var next = plan
        for index in next.beats.indices where next.beats[index].templateArea != nil {
            let old = next.beats[index].boardFrame
            let height = make(next.beats[index], width: old.width, typography: typography).height
            guard abs(height - old.height) > 0.5 else { continue }
            next.beats[index].height = height
            guard pushing, height > old.height else { continue }
            let grown = next.beats[index].boardFrame
            let below = next.beats.indices.filter { other in
                let frame = next.beats[other].boardFrame
                return other != index && frame.minY >= old.maxY - 0.5 && frame.minX < old.maxX && frame.maxX > old.minX
            }
            guard let top = below.map({ next.beats[$0].y }).min(), top < grown.maxY + Metrics.gap else { continue }
            let grid = next.snapsToGrid ? ScreenplayBeatBoardLayout.grid : 1
            let shift = ((grown.maxY - old.maxY) / grid).rounded(.up) * grid
            for other in below { next.beats[other].y = min(20_000, next.beats[other].y + shift) }
        }
        return next
    }

    /// Once, when 资料 cards first show their small cards: 主题, 人物 and
    /// 情节 cards narrower than two columns widen to `materialWidth`, take
    /// their new heights, and line up again beside the board's own cards, a
    /// column for each group in the order they were in. Free cards stay put.
    static func tiling(_ plan: ScreenplayStoryPlan, typography: InterfaceTypography = .stored) -> ScreenplayStoryPlan {
        guard !plan.materialsTiled else { return plan }
        var next = plan
        next.materialsTiled = true
        let twoColumns = Metrics.minimumTileWidth * 2 + Metrics.gap
        for index in next.beats.indices where next.beats[index].templateArea?.pillar != nil
            && next.beats[index].width < twoColumns {
            next.beats[index].width = ScreenplayBeat.materialWidth
        }
        next = fitting(next, typography: typography, pushing: false)
        let grid = ScreenplayBeatBoardLayout.grid
        func snapped(_ value: Double) -> Double { (value / grid).rounded(.up) * grid }
        let freeRight = next.beats.filter { $0.templateArea == nil }.map(\.boardFrame.maxX).max()
        var x = freeRight.map { snapped($0) + grid * 2 } ?? grid
        for group in StoryMaterialGroup.allCases {
            let members = next.beats.indices
                .filter { next.beats[$0].templateArea?.materialGroup == group }
                .sorted { (next.beats[$0].x, next.beats[$0].y) < (next.beats[$1].x, next.beats[$1].y) }
            var y = grid
            var widest = 0.0
            for index in members {
                let height = next.beats[index].height
                if widest > 0, y + height > Metrics.columnHeight {
                    x += snapped(widest) + grid
                    y = grid
                    widest = 0
                }
                next.beats[index].x = x
                next.beats[index].y = y
                y += snapped(height) + grid
                widest = max(widest, next.beats[index].width)
            }
            if widest > 0 { x += snapped(widest) + grid }
        }
        return next
    }
}

// MARK: Drawing

/// The small cards of one 资料 entry, flat in the entry's colour on the board.
struct ScreenplayMaterialCardFace: View {
    let beat: ScreenplayBeat
    let area: WorkshopArea
    let layout: ScreenplayMaterialCardLayout
    /// Things 正文整理 found for this entry.
    var news = 0

    private typealias Metrics = ScreenplayMaterialCardLayout.Metrics
    private typealias Style = ScreenplayMaterialCardLayout.Style
    @Environment(\.interfaceTypography) private var typography
    private var colored: Bool { beat.color.fill != nil }
    private var ink: Color { colored ? Color.black : Color.primary }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(layout.tiles) { tile in
                content(of: tile)
                    .padding(.horizontal, Metrics.paddingX)
                    .padding(.vertical, Metrics.paddingY)
                    .frame(width: tile.frame.width, height: tile.frame.height, alignment: .topLeading)
                    .background(beat.color.fill ?? ScreenplayPlanningPalette.card)
                    .clipped()
                    .offset(x: tile.frame.minX, y: tile.frame.minY)
            }
        }
        .frame(width: layout.tiles.first?.frame.width, height: layout.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func content(of tile: ScreenplayMaterialCardLayout.Tile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if tile.isHead { tag }
            if let heading = tile.heading {
                Text(heading)
                    .interfaceFont(Style.heading)
                    .foregroundStyle(heading == StoryForm.remainderLabel ? ink.opacity(0.6) : ink)
                    .lineLimit(1)
            }
            ForEach(Array(tile.rows.enumerated()), id: \.element.id) { index, row in
                self.row(row, beside: tile.labelsBeside)
                    .padding(.top, index == 0 ? (tile.isHead ? Metrics.tagSpacing : Metrics.headingSpacing)
                                              : Metrics.rowSpacing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ row: ScreenplayMaterialCardLayout.Row, beside: Bool) -> some View {
        let text = Text(row.text)
            .interfaceFont(Style.of(row.role))
            .foregroundStyle(row.role == .placeholder ? ScreenplayPlanningPalette.placeholder : ink)
            .lineLimit(row.lines)
            .fixedSize(horizontal: false, vertical: true)
        if beside, let label = row.label {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.besideSpacing) {
                Text(label)
                    .interfaceFont(Style.beside)
                    .foregroundStyle(ink.opacity(0.55))
                    .lineLimit(1)
                    .frame(width: typography.pointSize(Metrics.besideLabelWidth), alignment: .leading)
                text
            }
        } else {
            VStack(alignment: .leading, spacing: Metrics.labelSpacing) {
                if let label = row.label {
                    Text(label)
                        .interfaceFont(Style.label)
                        .foregroundStyle(ink.opacity(0.55))
                        .lineLimit(1)
                }
                text
            }
        }
    }

    /// The type this entry is, and how much 正文整理 found for it.
    private var tag: some View {
        let group = area.materialGroup
        return HStack(spacing: 4) {
            Image(systemName: group.icon)
            Text(group == .legacy ? "待整理 · \(area.title)" : group.title)
            Spacer(minLength: 4)
            if news > 0 {
                Label("\(news)", systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
                    .help("正文整理有 \(news) 条新信息，打开这条资料可以整合进去")
                    .accessibilityLabel("\(news) 条新信息")
            }
        }
        .interfaceFont(Style.tag)
        .foregroundStyle(ink.opacity(0.6))
        .lineLimit(1)
        .help(group.explanation)
    }
}
