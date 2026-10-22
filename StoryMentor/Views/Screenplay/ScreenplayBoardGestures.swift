import AppKit
import SwiftUI

final class ScreenplayPanCoordinator {
    var onChange: (CGSize, CGPoint) -> Void = { _, _ in }
    var onEnd: (CGSize, CGPoint) -> Void = { _, _ in }
    var onCancel: () -> Void = {}
    var accepts: (CGPoint) -> Bool = { _ in true }
    var acceptsTap: ((CGPoint) -> Bool)? = nil
    var onTap: ((CGPoint, Int) -> Void)? = nil
    var space: String = ""
    var currentPointInSpace: ((String) -> CGPoint)?
    var cursor = NSCursor.closedHand
    var pushedCursor = false
    var decided = false
    var accepted = false
}

final class ScreenplayPanGestureRecognizer: NSPanGestureRecognizer {
    weak var coordinator: ScreenplayPanCoordinator?
    private var startPoint: NSPoint = .zero
    private var didExceedThreshold = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delaysPrimaryMouseButtonEvents = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delaysPrimaryMouseButtonEvents = false
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = event.locationInWindow
        didExceedThreshold = false
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if !didExceedThreshold {
            let current = event.locationInWindow
            if hypot(current.x - startPoint.x, current.y - startPoint.y) >= 4 {
                didExceedThreshold = true
            }
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let current = event.locationInWindow
        let moved = hypot(current.x - startPoint.x, current.y - startPoint.y)
        if !didExceedThreshold && moved < 4 {
            MainActor.assumeIsolated {
                guard let coordinator, let onTap = coordinator.onTap else { return }
                let localPoint = location(in: view)
                let isAccepted: Bool
                if let acceptsTap = coordinator.acceptsTap {
                    isAccepted = acceptsTap(localPoint)
                } else {
                    let boardPoint = coordinator.currentPointInSpace?(coordinator.space) ?? localPoint
                    isAccepted = coordinator.accepts(boardPoint) || coordinator.accepts(localPoint)
                }
                if isAccepted {
                    onTap(localPoint, event.clickCount)
                }
            }
        }
        super.mouseUp(with: event)
    }
}

struct ScreenplayStablePan: NSGestureRecognizerRepresentable {
    var space: String
    var locationSpace: String? = nil
    var cursor: NSCursor = .closedHand
    var accepts: (CGPoint) -> Bool = { _ in true }
    var acceptsTap: ((CGPoint) -> Bool)? = nil
    var onTap: ((CGPoint, Int) -> Void)? = nil
    var onChange: (CGSize, CGPoint) -> Void
    var onEnd: (CGSize, CGPoint) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator(converter: CoordinateSpaceConverter) -> ScreenplayPanCoordinator {
        ScreenplayPanCoordinator()
    }

    func makeNSGestureRecognizer(context: Context) -> ScreenplayPanGestureRecognizer {
        let recognizer = ScreenplayPanGestureRecognizer(target: nil, action: nil)
        recognizer.coordinator = context.coordinator
        return recognizer
    }

    func updateNSGestureRecognizer(_ recognizer: ScreenplayPanGestureRecognizer, context: Context) {
        context.coordinator.onChange = onChange
        context.coordinator.onEnd = onEnd
        context.coordinator.onCancel = onCancel
        context.coordinator.accepts = accepts
        context.coordinator.acceptsTap = acceptsTap
        context.coordinator.onTap = onTap
        context.coordinator.cursor = cursor
        context.coordinator.space = space
        context.coordinator.currentPointInSpace = { space in
            context.converter.location(in: .named(space))
        }
        recognizer.coordinator = context.coordinator
    }

    func handleNSGestureRecognizerAction(_ recognizer: ScreenplayPanGestureRecognizer, context: Context) {
        let translation = context.converter.translation(in: .named(space)) ?? .zero
        let location = context.converter.location(in: .named(locationSpace ?? space))
        let originPoint = context.converter.location(in: .named(space))
        let delta = CGSize(width: translation.x, height: translation.y)
        if !context.coordinator.decided {
            context.coordinator.decided = true
            // translation and location share `space`, so this is the mouse-down point, not the point after hysteresis.
            let start = CGPoint(x: originPoint.x - translation.x, y: originPoint.y - translation.y)
            context.coordinator.accepted = context.coordinator.accepts(start)
            if context.coordinator.accepted {
                context.coordinator.cursor.push()
                context.coordinator.pushedCursor = true
            }
        }
        guard context.coordinator.accepted else { return }

        switch recognizer.state {
        case .began, .changed:
            context.coordinator.onChange(delta, location)
        case .ended:
            cleanUp(context)
            context.coordinator.onEnd(delta, location)
        case .cancelled, .failed:
            cleanUp(context)
            context.coordinator.onCancel()
        default:
            break
        }
    }

    private func cleanUp(_ context: Context) {
        if context.coordinator.pushedCursor {
            NSCursor.pop()
            context.coordinator.pushedCursor = false
        }
        context.coordinator.decided = false
        context.coordinator.accepted = false
    }
}

/// Hold the middle mouse button and drag to move the board under the pointer,
/// as in a drawing app. Put it inside the scrolling content: it scrolls the
/// scroll view around it directly, so no view state changes while panning.
/// Scroll wheel events over the board are intercepted to cancel wheel browsing.
struct ScreenplayMiddleButtonPan: NSViewRepresentable {
    func makeNSView(context: Context) -> PanView { PanView() }
    func updateNSView(_ view: PanView, context: Context) {}

    static func dismantleNSView(_ view: PanView, coordinator: ()) {
        view.stopMonitoring()
    }

    final class PanView: NSView {
        private var monitor: Any?
        /// The pointer, in the window, and the visible origin when the button went down.
        private var start: (pointer: NSPoint, origin: NSPoint)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseDragged, .otherMouseUp, .scrollWheel]) { [weak self] event in
                let handled = MainActor.assumeIsolated { self?.handle(event) ?? false }
                return handled ? nil : event
            }
        }

        func handle(_ event: NSEvent) -> Bool {
            if event.type == .scrollWheel {
                return interceptScrollWheel(event)
            }
            guard event.window === window, event.buttonNumber == 2 else { return false }
            switch event.type {
            case .otherMouseDown: return begin(at: event.locationInWindow)
            case .otherMouseDragged: return drag(to: event.locationInWindow)
            case .otherMouseUp: return end()
            default: return false
            }
        }

        /// Whether the given window point lies over this board's visible viewport.
        func isOverBoard(pointerInWindow pointer: NSPoint) -> Bool {
            guard let scrollView = enclosingScrollView, !isHiddenOrHasHiddenAncestor else { return false }
            let pointInScrollView = scrollView.convert(pointer, from: nil)
            return scrollView.bounds.contains(pointInScrollView)
        }

        /// Cancels scroll wheel browsing over the beat board so browsing is only via holding the middle mouse button.
        func interceptScrollWheel(_ event: NSEvent) -> Bool {
            guard let window, window.attachedSheet == nil, event.window === window else { return false }
            return isOverBoard(pointerInWindow: event.locationInWindow)
        }

        /// The button went down at this window point; false when it is not over the board.
        func begin(at pointer: NSPoint) -> Bool {
            guard isOverBoard(pointerInWindow: pointer), let scrollView = enclosingScrollView else { return false }
            start = (pointer, scrollView.contentView.bounds.origin)
            NSCursor.closedHand.push()
            return true
        }

        /// The board follows the pointer, and stops at its edges.
        func drag(to pointer: NSPoint) -> Bool {
            guard let start, let scrollView = enclosingScrollView, let document = scrollView.documentView else { return false }
            let clip = scrollView.contentView
            var origin = start.origin
            origin.x -= pointer.x - start.pointer.x
            // Window points grow upward; a flipped clip view's grow down.
            origin.y += (clip.isFlipped ? 1 : -1) * (pointer.y - start.pointer.y)
            origin.x = min(max(0, origin.x), max(0, document.frame.width - clip.bounds.width))
            origin.y = min(max(0, origin.y), max(0, document.frame.height - clip.bounds.height))
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return true
        }

        func end() -> Bool {
            guard start != nil else { return false }
            start = nil
            NSCursor.pop()
            return true
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if start != nil { NSCursor.pop() }
            start = nil
        }
    }
}
