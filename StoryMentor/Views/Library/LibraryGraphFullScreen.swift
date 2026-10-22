import AppKit
import Observation
import SwiftUI

/// Keep the SwiftUI-owned placeholder in its pane. Only its hosted content
/// moves into a native fullscreen window, so pane layout cannot shrink it.
@MainActor
@Observable
final class LibraryGraphFullScreen: NSObject, NSWindowDelegate {
    private(set) var isPresented = false
    @ObservationIgnored weak var host: NSView?
    @ObservationIgnored weak var contentView: NSView?
    @ObservationIgnored private var fullScreenWindow: NSWindow?
    @ObservationIgnored private weak var sourceWindow: NSWindow?
    @ObservationIgnored private var escapeMonitor: Any?
    @ObservationIgnored private var transitioning = false
    @ObservationIgnored private var exitsAfterEntering = false

    func toggle() {
        if isPresented { exit() }
        else { enter() }
    }

    func enter() {
        guard let host, let contentView, let source = host.window,
              let screen = source.screen, !isPresented else { return }
        sourceWindow = source
        let window = NSWindow(contentRect: screen.visibleFrame,
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false, screen: screen)
        window.title = "关系图"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        contentView.removeFromSuperview()
        window.contentView = contentView
        fullScreenWindow = window
        isPresented = true
        transitioning = true
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, self.isPresented, event.keyCode == 53,
                      event.window === self.fullScreenWindow else { return false }
                self.exit()
                return true
            }
            return handled ? nil : event
        }
        window.toggleFullScreen(nil)
    }

    func exit() {
        guard let window = fullScreenWindow else { return }
        if transitioning {
            exitsAfterEntering = true
        } else if window.styleMask.contains(.fullScreen) {
            transitioning = true
            window.toggleFullScreen(nil)
        } else {
            restore()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        transitioning = false
        if exitsAfterEntering { exitsAfterEntering = false; exit() }
    }

    func windowWillExitFullScreen(_ notification: Notification) { transitioning = true }
    func windowDidExitFullScreen(_ notification: Notification) { restore() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { restore() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        transitioning = false
        exitsAfterEntering = false
    }
    func windowWillClose(_ notification: Notification) { restore() }

    /// Also called when SwiftUI removes the original pane.
    func restore() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        guard let window = fullScreenWindow else { return }
        fullScreenWindow = nil
        window.delegate = nil
        if let host, let contentView {
            contentView.removeFromSuperview()
            host.addSubview(contentView)
            contentView.frame = host.bounds
            contentView.autoresizingMask = [.width, .height]
        }
        window.contentView = nil
        window.orderOut(nil)
        window.close()
        transitioning = false
        exitsAfterEntering = false
        isPresented = false
        sourceWindow?.makeKeyAndOrderFront(nil)
        sourceWindow = nil
    }
}

struct LibraryGraphFullScreenHost<Content: View>: NSViewRepresentable {
    let presentation: LibraryGraphFullScreen
    let content: Content

    func makeNSView(context: Context) -> Container {
        let view = Container(content: content)
        presentation.host = view
        presentation.contentView = view.hosting
        context.coordinator.presentation = presentation
        return view
    }

    func updateNSView(_ view: Container, context: Context) {
        view.hosting.rootView = AnyView(content.interfaceTypographyPreferences().defaultAppStorage(EditorPreferences.defaults))
    }

    static func dismantleNSView(_ view: Container, coordinator: Coordinator) {
        coordinator.presentation?.restore()
        coordinator.presentation?.host = nil
        coordinator.presentation?.contentView = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Container: NSView {
        let hosting: NSHostingView<AnyView>

        init(content: Content) {
            hosting = NSHostingView(rootView: AnyView(content.interfaceTypographyPreferences().defaultAppStorage(EditorPreferences.defaults)))
            hosting.sizingOptions = []
            super.init(frame: .zero)
            hosting.autoresizingMask = [.width, .height]
            addSubview(hosting)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layout() {
            super.layout()
            if hosting.superview === self { hosting.frame = bounds }
        }
    }

    final class Coordinator {
        weak var presentation: LibraryGraphFullScreen?
    }
}
