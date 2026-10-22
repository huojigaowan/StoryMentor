import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import StoryMentor

/// A 资料 card on the board is a few small cards laid out from its table, and
/// the board pans with the middle mouse button.
@MainActor
struct ScreenplayMaterialCardTests {
    private let typography = InterfaceTypography()

    private func material(_ area: WorkshopArea, title: String, body: String, width: Double = ScreenplayBeat.materialWidth,
                          x: Double = 40, y: Double = 40) -> ScreenplayBeat {
        ScreenplayBeat(title: title, body: body, x: x, y: y, width: width, templateAreaRaw: area.rawValue)
    }

    private func layout(_ beat: ScreenplayBeat) -> ScreenplayMaterialCardLayout {
        .make(beat, width: beat.width, typography: typography)
    }

    @Test func themeSplitsIntoAKeyLineAndACardPerSection() throws {
        let body = """
        主题：前世被栽赃致死的沈清晏重活一世，凭实证让仇人自食恶果。
        题材与形式：古装重生复仇剧。
        提炼过程：从前世被夺掌家权的结局出发。
        意义的增长点：把爽快报复深化为识大体的拆解。
        怎样呈现：靠物证与动作交锋。
        已核对：先定主题
        """
        let card = layout(material(.theme, title: "主题", body: body))
        let head = try #require(card.tiles.first)
        #expect(head.isHead)
        // The tag already says 主题: no title, and the judgment without a label.
        #expect(head.rows.map(\.role) == [.headline])
        #expect(head.rows[0].label == nil)
        #expect(head.rows[0].text.hasPrefix("前世被栽赃"))
        #expect(card.tiles.dropFirst().map(\.heading) == ["来源", "思想包装", "呈现"])
        let source = try #require(card.tiles.first { $0.heading == "来源" })
        #expect(source.rows.map(\.label) == ["题材与形式", "提炼过程"])
        // A section of one column needs no label under its heading.
        #expect(card.tiles.first { $0.heading == "呈现" }?.rows.first?.label == nil)
        // Two columns at the card's width, side by side under the key line, none overlapping.
        #expect(Set(card.tiles.dropFirst().map(\.frame.minX)).count == 2)
        #expect(Double(head.frame.width) == ScreenplayBeat.materialWidth)
        for (index, a) in card.tiles.enumerated() {
            for b in card.tiles[(index + 1)...] { #expect(!a.frame.intersects(b.frame)) }
        }
        let bottom = try #require(card.tiles.map { Double($0.frame.maxY) }.max())
        #expect(card.height == bottom.rounded(.up))
        // Every column reaches the bottom: the entry is one rectangle, with no
        // empty board inside it.
        for x in Set(card.tiles.dropFirst().map(\.frame.minX)) {
            #expect(card.tiles.filter { $0.frame.minX == x }.map { Double($0.frame.maxY) }.max() == card.height)
        }
        // One section takes the whole width rather than leave a column empty.
        let single = layout(material(.theme, title: "主题", body: "怎样呈现：靠物证与动作交锋。"))
        #expect(single.tiles.count == 2)
        #expect(Double(single.tiles[1].frame.width) == ScreenplayBeat.materialWidth)
        #expect(Double(single.tiles[1].frame.maxY) == single.height)
        // Narrow, they stack in one column.
        let narrow = layout(material(.theme, title: "主题", body: body, width: 240))
        #expect(Set(narrow.tiles.map(\.frame.minX)) == [0])
        #expect(narrow.height > card.height)
    }

    @Test func aPersonLeadsWithTheirNameAndWhatTheyWant() throws {
        let body = "生理维度：女性\n社会维度：顾家长媳\n想要什么：夺回掌家权\n开头：隐忍\n结尾：果决"
        let card = layout(material(.characters, title: "沈清晏", body: body))
        let head = try #require(card.tiles.first)
        #expect(head.rows.map(\.text) == ["沈清晏", "夺回掌家权"])
        #expect(head.rows[1].label == "想要什么")
        #expect(card.tiles.dropFirst().map(\.heading) == ["三维度", "弧光"])
        // 动机 holds only the key line, so it has no card of its own.
        #expect(!card.tiles.contains { $0.heading == "动机" })

        let empty = layout(material(.characters, title: "", body: ""))
        #expect(empty.tiles.count == 1)
        #expect(empty.tiles[0].rows.map(\.role) == [.placeholder, .placeholder])
    }

    @Test func plotTenthsAreANumberedListAndOldTextKeepsItsCard() throws {
        // Text before the first column is the old entry's own, kept as 原资料.
        let body = "旧笔记，没有栏目\n主动机线：沈清晏追查账册\n1/10：夜盗账房\n3/10：伪造茶引\n10/10：东宫查验"
        let card = layout(material(.structure, title: "情节", body: body))
        #expect(card.tiles[0].rows.map(\.label) == ["主动机线"])
        let tenths = try #require(card.tiles.first { $0.heading == "十分法" })
        #expect(tenths.labelsBeside)
        #expect(tenths.rows.map(\.label) == ["1/10", "3/10", "10/10"])
        #expect(tenths.rows.allSatisfy { $0.lines == 1 })
        #expect(card.tiles.last?.heading == StoryForm.remainderLabel)
        #expect(card.tiles.last?.rows.first?.text == "旧笔记，没有栏目")

        let legacy = layout(material(.location, title: "账房", body: "顾家后宅。", width: 240))
        #expect(legacy.tiles.count == 1)
        #expect(legacy.tiles[0].rows.map(\.text) == ["账房", "顾家后宅。"])
    }

    @Test func aGrowingCardPushesTheColumnBelowItDown() throws {
        var plan = ScreenplayStoryPlan()
        let theme = material(.theme, title: "主题", body: "", x: 40, y: 40)
        let under = ScreenplayBeat(title: "下面", x: 40, y: 160)
        let beside = ScreenplayBeat(title: "旁边", x: 600, y: 160)
        plan.beats = [theme, under, beside]
        let fitted = ScreenplayMaterialCardLayout.fitting(plan, typography: typography)
        let short = try #require(fitted.beats.first { $0.id == theme.id })
        #expect(short.height == layout(short).height)
        #expect(fitted.beats[1].y == 160)

        var written = fitted
        written.beats[0].body = (1...10).map { "\($0)/10：一个转折" }.joined(separator: "\n")
            + "\n题材与形式：古装\n提炼过程：从结局出发\n真实具体的故事：账房夜盗"
        let grown = ScreenplayMaterialCardLayout.fitting(written, typography: typography)
        let tall = try #require(grown.beats.first { $0.id == theme.id })
        #expect(tall.height > short.height)
        let moved = try #require(grown.beats.first { $0.id == under.id })
        #expect(moved.y >= tall.boardFrame.maxY)
        #expect(moved.y.truncatingRemainder(dividingBy: ScreenplayBeatBoardLayout.grid) == 0)
        #expect(grown.beats.first { $0.id == beside.id }?.y == 160)
        // Shrinking leaves the column where it is; without pushing nothing moves.
        var cleared = grown
        cleared.beats[0].body = ""
        let shrunk = ScreenplayMaterialCardLayout.fitting(cleared, typography: typography)
        #expect(shrunk.beats.first { $0.id == under.id }?.y == moved.y)
        #expect(ScreenplayMaterialCardLayout.fitting(written, typography: typography, pushing: false).beats[1].y == 160)
    }

    @Test func materialsWidenAndLineUpOnceWhenTheyFirstShowSmallCards() throws {
        var plan = ScreenplayStoryPlan()
        plan.materialsOnBoard = true
        let idea = ScreenplayBeat(title: "灵感", x: 40, y: 40)
        let theme = material(.theme, title: "主题", body: "主题：复仇的代价", width: 440, x: 600, y: 40)
        let people = ["沈清晏", "安若初", "顾珩"].enumerated().map { index, name in
            material(.characters, title: name, body: "生理维度：女性\n社会维度：顾家", width: 200, x: 1080, y: 40 + Double(index) * 136)
        }
        let old = material(.location, title: "账房", body: "后宅", width: 240, x: 40, y: 400)
        plan.beats = [idea, theme] + people.reversed() + [old]

        let tiled = ScreenplayMaterialCardLayout.tiling(plan, typography: typography)
        #expect(tiled.materialsTiled)
        func beat(_ id: UUID) throws -> ScreenplayBeat { try #require(tiled.beats.first { $0.id == id }) }
        #expect(try beat(idea.id).boardFrame == idea.boardFrame)
        #expect(try beat(theme.id).width == 440)
        #expect(try people.allSatisfy { try beat($0.id).width == ScreenplayBeat.materialWidth })
        #expect(try beat(old.id).width == 240)
        // 主题, then 人物 in the order they stood, then 待整理, past the free cards.
        #expect(try beat(theme.id).origin == CGPoint(x: 360, y: 40))
        #expect(try beat(people[0].id).x == 840)
        #expect(try beat(people[0].id).y < beat(people[1].id).y)
        #expect(try beat(people[1].id).y < beat(people[2].id).y)
        #expect(try beat(old.id).x > beat(people[0].id).x)
        let frames = tiled.beats.map(\.boardFrame)
        for (index, a) in frames.enumerated() {
            for b in frames[(index + 1)...] { #expect(!a.intersects(b)) }
        }
        var moved = tiled
        moved.beats[1].x = 0
        #expect(ScreenplayMaterialCardLayout.tiling(moved, typography: typography) == moved)
        let saved = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONEncoder().encode(tiled))
        #expect(saved.materialsTiled)
        #expect(try !JSONDecoder().decode(ScreenplayStoryPlan.self, from: Data(#"{"beats":[]}"#.utf8)).materialsTiled)
    }

    @Test func theMiddleButtonDragsTheBoardAndStopsAtItsEdges() throws {
        let content = Color.clear
            .frame(width: 2000, height: 1500)
            .background { ScreenplayMiddleButtonPan() }
        let host = NSHostingView(rootView: ScrollView([.horizontal, .vertical]) { content }.frame(width: 400, height: 300))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.contentView = host
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> ScreenplayMiddleButtonPan.PanView? {
            (view as? ScreenplayMiddleButtonPan.PanView) ?? view.subviews.lazy.compactMap(find).first
        }
        let pan = try #require(find(host))
        let scrollView = try #require(pan.enclosingScrollView)
        let clip = scrollView.contentView
        let start = clip.bounds.origin
        #expect(pan.begin(at: NSPoint(x: 200, y: 150)))
        // Pulling the pointer left and up shows more of the board to the right and below.
        #expect(pan.drag(to: NSPoint(x: 100, y: 230)))
        #expect(abs(clip.bounds.origin.x - (start.x + 100)) < 0.5)
        #expect(abs(abs(clip.bounds.origin.y - start.y) - 80) < 0.5)
        #expect(pan.drag(to: NSPoint(x: 5000, y: 150)))
        #expect(clip.bounds.origin.x == 0)
        #expect(pan.end())
        #expect(!pan.end())
        // Outside the board the button is left alone.
        #expect(!pan.begin(at: NSPoint(x: 900, y: 900)))
        window.contentView = nil
    }

    @Test func scrollWheelOverTheBoardIsInterceptedToPreventWheelBrowsing() throws {
        let content = Color.clear
            .frame(width: 2000, height: 1500)
            .background { ScreenplayMiddleButtonPan() }
        let host = NSHostingView(rootView: ScrollView([.horizontal, .vertical]) { content }.frame(width: 400, height: 300))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.contentView = host
        host.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        host.layoutSubtreeIfNeeded()
        func find(_ view: NSView) -> ScreenplayMiddleButtonPan.PanView? {
            (view as? ScreenplayMiddleButtonPan.PanView) ?? view.subviews.lazy.compactMap(find).first
        }
        let pan = try #require(find(host))

        #expect(pan.isOverBoard(pointerInWindow: NSPoint(x: 200, y: 150)))
        #expect(!pan.isOverBoard(pointerInWindow: NSPoint(x: 900, y: 900)))

        window.contentView = nil
    }
}

private extension ScreenplayBeat {
    var origin: CGPoint { boardFrame.origin }
}
