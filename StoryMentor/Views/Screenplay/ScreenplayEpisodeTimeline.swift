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
    static let laneResizeHandleHeight = 6.0
    static let barInset = 4.0
    static let rulerHeight = 27.0
    static let scriptHeight = 15.0
    static let scrollerHeight = 17.0
    static let defaultPointsPerPage = 120.0
    static let minimumPointsPerPage = 6.0
    static let maximumPointsPerPage = 960.0

    static func lanesHeight(_ lanes: [ScreenplayOutlineLane]) -> Double {
        lanes.reduce(0) { $0 + $1.height }
    }

    static func height(lanes: [ScreenplayOutlineLane]) -> Double {
        lanesHeight(lanes) + rulerHeight + scriptHeight + scrollerHeight
    }

    static func barHeight(laneHeight: Double) -> Double {
        laneHeight - laneResizeHandleHeight - barInset * 2
    }

    static func visibleHeight(lanes: [ScreenplayOutlineLane], maximum: Double) -> Double {
        min(height(lanes: lanes), max(100, maximum))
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

    private var parsed: [Int: (text: String, assignments: Data, scenes: [Scene])] = [:]

    /// `overrides`: the author's explicit element choices, so a paragraph set
    /// to 场景标题 starts a scene here as it does in the sidebar. They are only
    /// decoded when the text or the stored assignments changed.
    func scenes(episode: Int, text: String, assignments: Data = Data(),
                overrides: () -> [FountainSceneHeadingOverride] = { [] }) -> [Scene] {
        if let kept = parsed[episode], kept.text == text, kept.assignments == assignments { return kept.scenes }
        let scenes = Self.scenes(in: text, overrides: overrides())
        parsed[episode] = (text, assignments, scenes)
        return scenes
    }

    /// A page is about 54 lines or a minute on screen, whichever the scene
    /// fills sooner.
    static func scenes(in text: String, overrides: [FountainSceneHeadingOverride] = []) -> [Scene] {
        FountainParser.scenes(in: text, overrides: overrides).map { scene in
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
