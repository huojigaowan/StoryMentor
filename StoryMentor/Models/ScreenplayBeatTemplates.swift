import CoreGraphics
import Foundation

nonisolated extension WorkshopArea {
    var beatColor: ScreenplayBeatColor {
        switch self {
        case .genre, .premise, .synopsis, .theme: .yellow
        case .characters, .viewpoint: .blue
        case .relationships, .expression: .pink
        case .conflict, .ending: .orange
        case .world, .rule, .location, .prop: .teal
        case .structure, .events, .storyline: .purple
        case .timeline, .information: .green
        case .outline, .sequence, .scenes: .gray
        case .manuscript: .gray
        }
    }
}

nonisolated extension ScreenplayStoryPlan {
    /// Existing workshop records stay authoritative. The board stores their
    /// layout and a snapshot, retaining the original IDs, locks and discussions.
    /// Episode manuscripts stay in the Final Draft editor; they are not board cards.
    func mergingWorkshop(_ document: StoryWorkshop) -> ScreenplayStoryPlan {
        var next = self
        let active = document.cards.filter { !$0.archived && $0.area != .manuscript }
        let archivedIDs = Set(document.cards.filter { $0.archived || $0.area == .manuscript }.map(\.id))
        let knownIDs = Set(document.cards.map(\.id))
        let removed = next.beats.filter { $0.workshopCardID.map { archivedIDs.contains($0) } ?? false }.map(\.id)
        for id in removed { next.removeBeat(id) }
        for i in next.beats.indices {
            if let id = next.beats[i].workshopCardID, !knownIDs.contains(id) { next.beats[i].workshopCardID = nil }
        }
        for card in active {
            if let i = next.beats.firstIndex(where: { $0.workshopCardID == card.id }) {
                next.beats[i].title = card.title
                next.beats[i].body = card.lock?.text ?? card.draft
                next.beats[i].templateAreaRaw = card.area.rawValue
            } else {
                let width = card.area.pillar == nil ? ScreenplayBeat.defaultWidth : ScreenplayBeat.materialWidth
                let spot = next.openSpot(width: width)
                next.beats.append(ScreenplayBeat(id: card.id, title: card.title, body: card.lock?.text ?? card.draft,
                    color: card.area.beatColor, x: spot.x, y: spot.y, width: width,
                    templateAreaRaw: card.area.rawValue, workshopCardID: card.id))
            }
        }
        return next
    }
}

nonisolated extension ScreenplayStoryPlan {
    /// The first place on the board, row by row from the top left in four
    /// card-wide columns, where a card this size keeps clear of every other.
    func openSpot(width: Double = ScreenplayBeat.defaultWidth,
                  height: Double = ScreenplayBeat.defaultHeight) -> CGPoint {
        let grid = ScreenplayBeatBoardLayout.grid
        let taken = beats.map { $0.boardFrame.insetBy(dx: -grid / 2, dy: -grid / 2) }
        let bottom = taken.map(\.maxY).max() ?? 0
        let step = (width / grid).rounded(.up) * grid + grid
        var y = grid
        while y <= bottom {
            for column in 0..<4 {
                let spot = CGRect(x: grid + Double(column) * step, y: y, width: width, height: height)
                if !taken.contains(where: { $0.intersects(spot) }) { return spot.origin }
            }
            y += grid
        }
        return CGPoint(x: grid, y: y)
    }

    /// The nearest place beside `frame` where a card this size keeps clear of
    /// every other: to its right first, then below it, then the first open
    /// place on the board.
    func openSpot(beside frame: CGRect, width: Double = ScreenplayBeat.defaultWidth,
                  height: Double = ScreenplayBeat.defaultHeight) -> CGPoint {
        let grid = ScreenplayBeatBoardLayout.grid
        let taken = beats.map { $0.boardFrame.insetBy(dx: -grid / 2, dy: -grid / 2) }
        func snapped(_ value: Double) -> Double { max(0, (value / grid).rounded() * grid) }
        let right = (0..<4).map { step in
            CGPoint(x: snapped(frame.maxX + grid + Double(step) * (width + grid)), y: snapped(frame.minY))
        }
        let below = (0..<4).map { step in
            CGPoint(x: snapped(frame.minX), y: snapped(frame.maxY + grid + Double(step) * (height + grid)))
        }
        for origin in right + below {
            let spot = CGRect(origin: origin, size: CGSize(width: width, height: height))
            if !taken.contains(where: { $0.intersects(spot) }) { return origin }
        }
        return openSpot(width: width, height: height)
    }

    /// 资料 cards beside the board's own, once: a column for each of 主题,
    /// 人物, 情节 and 待整理 in that order, eight cards to a column, each card
    /// keeping its size. Nothing else on the board moves.
    func placingMaterialsOnBoard() -> ScreenplayStoryPlan {
        guard !materialsOnBoard else { return self }
        var next = self
        next.materialsOnBoard = true
        let grid = ScreenplayBeatBoardLayout.grid
        func snapped(_ value: Double) -> Double { (value / grid).rounded(.up) * grid }
        let freeRight = beats.filter { $0.templateArea == nil }.map(\.boardFrame.maxX).max()
        var x = freeRight.map { snapped($0) + grid * 2 } ?? grid
        for group in StoryMaterialGroup.allCases {
            let members = beats.indices.filter { beats[$0].templateArea?.materialGroup == group }
            for start in stride(from: 0, to: members.count, by: 8) {
                let column = members[start..<min(start + 8, members.count)]
                var y = grid
                for index in column {
                    next.beats[index].x = x
                    next.beats[index].y = y
                    y += snapped(beats[index].height) + grid
                }
                x += snapped(column.map { beats[$0].width }.max() ?? ScreenplayBeat.defaultWidth) + grid
            }
        }
        return next
    }
}
