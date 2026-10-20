import AppKit
import SwiftUI

/// Native pan in a named space that does not move with the card. SwiftUI `DragGesture`
/// plus `ScrollView` resets translation while the view moves, which is the board jitter.
/// `NSGestureRecognizerRepresentable` is the current macOS 26+ bridge and keeps the
/// pointer and the card in the same coordinate space for the whole drag.
@MainActor
final class ScreenplayPanCoordinator {
    var onChange: (CGSize, CGPoint) -> Void = { _, _ in }
    var onEnd: (CGSize, CGPoint) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    /// Board-space point at the start of the drag. Return false to ignore a corner resize.
    var accepts: (CGPoint) -> Bool = { _ in true }
    var cursor = NSCursor.closedHand
    var pushedCursor = false
    var decided = false
    var accepted = false
}

struct ScreenplayStablePan: NSGestureRecognizerRepresentable {
    var space: String
    var locationSpace: String? = nil
    var cursor: NSCursor = .closedHand
    var accepts: (CGPoint) -> Bool = { _ in true }
    var onChange: (CGSize, CGPoint) -> Void
    var onEnd: (CGSize, CGPoint) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator(converter: CoordinateSpaceConverter) -> ScreenplayPanCoordinator {
        ScreenplayPanCoordinator()
    }

    func makeNSGestureRecognizer(context: Context) -> NSPanGestureRecognizer {
        // Primary mouse button is the default mask. Trackpad scrolling stays with the scroll view.
        NSPanGestureRecognizer()
    }

    func updateNSGestureRecognizer(_ recognizer: NSPanGestureRecognizer, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onEnd = onEnd
        context.coordinator.onCancel = onCancel
        context.coordinator.accepts = accepts
        context.coordinator.cursor = cursor
    }

    func handleNSGestureRecognizerAction(_ recognizer: NSPanGestureRecognizer, context: Context) {
        let translation = context.converter.translation(in: .named(space)) ?? .zero
        let location = context.converter.location(in: .named(locationSpace ?? space))
        let originPoint = context.converter.location(in: .named(space))
        let delta = CGSize(width: translation.x, height: translation.y)
        if !context.coordinator.decided {
            context.coordinator.decided = true
            // translation and location share `space`, so this is the mouse-down point, not the point after hysteresis.
            let start = CGPoint(x: originPoint.x - translation.x, y: originPoint.y - translation.y)
            context.coordinator.accepted = context.coordinator.accepts(start)
        }
        let finished = recognizer.state == .ended || recognizer.state == .cancelled || recognizer.state == .failed
        defer {
            if finished {
                context.coordinator.decided = false
                context.coordinator.accepted = false
            }
        }
        // A corner resize shares this view. Ignoring the pan here keeps the card from moving with it.
        guard context.coordinator.accepted else { return }
        switch recognizer.state {
        case .began, .changed:
            if !context.coordinator.pushedCursor {
                context.coordinator.cursor.push()
                context.coordinator.pushedCursor = true
            }
            context.coordinator.onChange(delta, location)
        case .ended:
            popCursor(context.coordinator)
            context.coordinator.onEnd(delta, location)
        case .cancelled, .failed:
            popCursor(context.coordinator)
            context.coordinator.onCancel()
        default:
            break
        }
    }

    private func popCursor(_ coordinator: ScreenplayPanCoordinator) {
        if coordinator.pushedCursor {
            NSCursor.pop()
            coordinator.pushedCursor = false
        }
    }
}
