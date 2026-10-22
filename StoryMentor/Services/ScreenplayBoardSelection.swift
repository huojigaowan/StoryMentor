import Foundation
import CoreGraphics

extension ScreenplayPlanningController {
    var boardSelectionIDs: Set<UUID> {
        // 资料 cards are on the board too.
        let visible = Set(plan.beats.map(\.id))
        if !pickedBoardBeatIDs.isEmpty { return pickedBoardBeatIDs.intersection(visible) }
        return Set(selectedBeatID.map { [$0] } ?? []).intersection(visible)
    }

    func selectBoardBeats(_ ids: Set<UUID>, primary: UUID? = nil) {
        let valid = ids.intersection(plan.beats.map(\.id))
        let nextPrimary = [primary, selectedBeatID].compactMap { $0 }.first { valid.contains($0) }
            ?? plan.beats.first { valid.contains($0.id) }?.id
        claimKeyboard()
        focusTitleBeatID = nil
        selectedConnectionID = nil
        selectedDigestID = nil
        selectionOnTimeline = false
        selectedBeatID = nextPrimary
        pickedBoardBeatIDs = valid
    }

    func toggleBoardBeat(_ id: UUID) {
        var picked = boardSelectionIDs
        if !picked.insert(id).inserted { picked.remove(id) }
        selectBoardBeats(picked, primary: id)
    }

    func selectBoardBeats(in rect: CGRect, adding base: Set<UUID> = []) {
        let inside = plan.beats.filter { $0.boardFrame.intersects(rect) }.map(\.id)
        selectBoardBeats(base.union(inside))
    }

    /// Pressing an already selected card starts a move without collapsing the group.
    func prepareBoardMove(_ id: UUID) {
        if connectingFrom != nil || !boardSelectionIDs.contains(id) {
            select(id)
        } else {
            claimKeyboard()
            focusTitleBeatID = nil
            selectedConnectionID = nil
            selectionOnTimeline = false
        }
        let ids = boardSelectionIDs
        guard ids.count > 1 else { return }
        boardMoveOrigins = Dictionary(uniqueKeysWithValues: plan.beats.filter { ids.contains($0.id) }
            .map { ($0.id, $0.boardFrame.origin) })
        boardMoveIDs = Set(boardMoveOrigins.keys)
        boardMoveDelta = .zero
        draggingBeatID = id
        dragHoverBeatID = nil
        cancelTimelineDrop()
    }

    /// Clamp the common displacement, never each card separately: spacing stays intact.
    func updateBoardMove(_ delta: CGSize) {
        guard !boardMoveOrigins.isEmpty else { return }
        boardMoveDelta = clampedBoardMove(delta)
    }

    private func clampedBoardMove(_ delta: CGSize) -> CGSize {
        let points = Array(boardMoveOrigins.values)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
              let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { return .zero }
        return CGSize(width: min(20_000 - maxX, max(-minX, delta.width)),
                      height: min(20_000 - maxY, max(-minY, delta.height)))
    }

    /// Align the grabbed card to the grid, translating every other card by the same amount.
    func commitBoardMove() {
        guard let id = draggingBeatID, let origin = boardMoveOrigins[id] else { return }
        let grid = plan.snapsToGrid ? ScreenplayBeatBoardLayout.grid : 1
        let delta = clampedBoardMove(CGSize(
            width: ((origin.x + boardMoveDelta.width) / grid).rounded() * grid - origin.x,
            height: ((origin.y + boardMoveDelta.height) / grid).rounded() * grid - origin.y))
        let origins = boardMoveOrigins
        change { value in
            for index in value.beats.indices {
                guard let start = origins[value.beats[index].id] else { continue }
                value.beats[index].x = start.x + delta.width
                value.beats[index].y = start.y + delta.height
            }
        }
    }
}
