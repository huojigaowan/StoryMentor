import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

/// The real screenplay page in a real window, for tests that press keys and
/// click. Saved window preferences of whoever runs the tests (which page is
/// open, the paper zoom) change what is on screen, so they are pinned here and
/// put back on close.
@MainActor
final class ScreenplayPageHarness {
    let container: ModelContainer
    let project: StoryProject
    let window: NSWindow
    private var savedDefaults: [String: Any?] = [:]
    private let previewToken: UUID

    /// `withWorkshop` gives the page the card store the app gives it, so entries
    /// can be locked. `clickable` puts the page in a panel that can be the key
    /// window without activating the test host, so mouse events sent through
    /// it reach SwiftUI's gestures.
    init(text: String, mode: ScreenplayPlanningMode, withWorkshop: Bool = false,
         size: CGSize = CGSize(width: 1100, height: 820), clickable: Bool = false,
         splitAxis: ScreenplaySplitAxis = .off, typewriter: Bool = false) throws {
        // The typewriter is pinned either way: the author's own setting must not
        // move the typing spot in these tests.
        let pinned: [String: Any] = [
            "storymentor.planning.mode": mode.rawValue,
            "storymentor.planning.split-axis": splitAxis.rawValue,
            "storymentor.screenplay.typewriter": typewriter,
            "storymentor.screenplay.typewriter.mark": ScreenplayTypewriterMark.line.rawValue,
            "storymentor.screenplay.overview": ScreenplayOverview.off.rawValue,
            "storymentor.paper.zoom": 1.0,
            "storymentor.paper.fit-width": true,
            "storymentor.outline.hidden": false,
            "storymentor.outline.points-per-page": ScreenplayTimelineLayout.defaultPointsPerPage,
            "storymentor.board.zoom": 1.0,
        ]
        for (key, value) in pinned {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        project = StoryProject(title: "页面测试")
        let episode = StoryEpisode(ordinal: 1, title: "", bodyText: text)
        episode.project = project
        project.episodes = [episode]
        project.activeEpisodeID = episode.id
        project.screenplayText = text
        container.mainContext.insert(project)
        try ProjectPersistenceStore.savePendingChanges(in: container.mainContext)
        let workshop = withWorkshop ? try WorkshopSession(projectID: project.id, store: .project(project.id)) : nil
        previewToken = CreativePreviewClient.beginTesting()
        let root = MinimalScreenplayDocumentView(project: project, documents: [project], writingSeed: .constant(""),
            onCreateDocument: { nil }, onSelectDocument: { _ in }, onRenameDocument: { _ in },
            workshopSession: workshop)
            // Never the author's own connection: a page left edited asks for 整理
            // when it closes, and that must not reach a real model.
            .environment(AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
                baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false,
                provider: .deepSeek)))
            .modelContainer(container)
            .frame(width: size.width, height: size.height)
        if clickable {
            let panel = NSPanel(contentRect: NSRect(x: 60, y: 60, width: size.width, height: size.height),
                                styleMask: [.titled, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.becomesKeyOnlyIfNeeded = false
            window = panel
        } else {
            window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: size.width, height: size.height),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        }
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: What is on the page

    static func subviews(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { subviews(of: $0) }
    }

    var paper: ScreenplayPaperTextView? {
        Self.subviews(of: window.contentView).compactMap { $0 as? ScreenplayPaperTextView }.first { $0.proposalMarks == nil }
    }
    var scrollView: NSScrollView? { paper?.enclosingScrollView }
    var editorCoordinator: FountainTextEditor.Coordinator? { paper?.delegate as? FountainTextEditor.Coordinator }
    var session: ScreenplayStudioSession? { editorCoordinator?.parent.studioSession }
    var planning: ScreenplayPlanningController? { session?.planningController }

    // MARK: Waiting

    func settle(_ seconds: Double = 0.3) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    func waitFor(seconds: Double = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !condition() {
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    /// The document is loaded and the planning controller exists.
    func waitForPage() async {
        await waitFor(seconds: 8) { self.paper != nil && self.planning != nil }
        await settle(0.5)
    }

    // MARK: Input

    /// A key the way the app's event loop sees it, so local monitors run first.
    func press(_ characters: String, keyCode: UInt16, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!
        NSApp.sendEvent(event)
    }

    func pressDelete() { press("\u{7f}", keyCode: 51) }
    func pressCommandZ() { press("z", keyCode: 6, flags: [.command]) }

    private var clickNumber = 0

    /// A left click at `point` of the paper (its own coordinates), delivered to
    /// the text view directly: the test host is not the active app, so the
    /// window would swallow the first click.
    func click(paperPoint point: NSPoint) {
        guard let paper else { return }
        clickNumber += 1
        let inWindow = paper.convert(point, to: nil)
        let now = ProcessInfo.processInfo.systemUptime
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: inWindow, modifierFlags: [], timestamp: now,
            windowNumber: window.windowNumber, context: nil, eventNumber: clickNumber, clickCount: 1, pressure: 1)!
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: inWindow, modifierFlags: [], timestamp: now + 0.05,
            windowNumber: window.windowNumber, context: nil, eventNumber: clickNumber, clickCount: 1, pressure: 0)!
        NSApp.postEvent(up, atStart: false)
        paper.mouseDown(with: down)
    }

    // MARK: Mouse on the planning page
    //
    // Gestures on the 节拍板 and the outline read events as the window passes
    // them on, so these go through the window. That needs a key window, which
    // a page made with `clickable` is: a panel that does not activate the app.

    /// A point of the planning area (top-left origin; it fills the window's
    /// content) in window coordinates.
    private func windowPoint(planning point: CGPoint) -> NSPoint {
        guard let host = window.contentView else { return point }
        return host.convert(NSPoint(x: point.x, y: host.isFlipped ? point.y : host.bounds.height - point.y), to: nil)
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint, time: TimeInterval, clicks: Int,
                       modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: time,
            windowNumber: window.windowNumber, context: nil, eventNumber: clickNumber, clickCount: clicks,
            pressure: type == .leftMouseUp ? 0 : 1)!
    }

    /// A window that is not key spends a click on becoming key, and another
    /// test's window may have taken the key status since this one opened.
    private func ensureKey() async {
        guard !window.isKeyWindow else { return }
        window.makeKeyAndOrderFront(nil)
        await waitFor(seconds: 2) { self.window.isKeyWindow }
        await settle(0.1)
    }

    func click(planningPoint point: CGPoint, modifiers: NSEvent.ModifierFlags = []) async {
        await ensureKey()
        let at = windowPoint(planning: point)
        let now = ProcessInfo.processInfo.systemUptime
        clickNumber += 1
        let down = mouse(.leftMouseDown, at: at, time: now, clicks: 1, modifiers: modifiers)
        let up = mouse(.leftMouseUp, at: at, time: now + 0.04, clicks: 1, modifiers: modifiers)
        // Modified clicks must pass through AppKit's local event monitors.
        if modifiers.isEmpty {
            window.sendEvent(down)
            window.sendEvent(up)
        } else {
            NSApp.sendEvent(down)
            NSApp.sendEvent(up)
        }
    }

    /// Two clicks a moment apart, as a hand makes them, so the page updates
    /// between them as it would.
    func doubleClick(planningPoint point: CGPoint) async {
        await ensureKey()
        let at = windowPoint(planning: point)
        for count in 1...2 {
            clickNumber += 1
            let time = ProcessInfo.processInfo.systemUptime
            window.sendEvent(mouse(.leftMouseDown, at: at, time: time, clicks: count))
            window.sendEvent(mouse(.leftMouseUp, at: at, time: time + 0.04, clicks: count))
            if count == 1 { await settle(0.12) }
        }
    }

    /// Press at `start`, move to `end` in small steps, release.
    func drag(fromPlanning start: CGPoint, to end: CGPoint, steps: Int = 12,
              modifiers: NSEvent.ModifierFlags = [], afterStep: ((CGPoint) -> Void)? = nil) async {
        await ensureKey()
        clickNumber += 1
        var time = ProcessInfo.processInfo.systemUptime
        func send(_ type: NSEvent.EventType, point: CGPoint, time: TimeInterval) {
            let event = mouse(type, at: windowPoint(planning: point), time: time, clicks: 1, modifiers: modifiers)
            if modifiers.isEmpty { window.sendEvent(event) }
            else { NSApp.sendEvent(event) }
        }
        send(.leftMouseDown, point: start, time: time)
        for step in 1...steps {
            let fraction = Double(step) / Double(steps)
            let point = CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
            time += 0.016
            send(.leftMouseDragged, point: point, time: time)
            await settle(0.016)
            afterStep?(point)
        }
        await settle(0.05)
        send(.leftMouseUp, point: end, time: time + 0.02)
    }

    func scrollBoard(by deltaY: CGFloat) {
        func findScrollView(_ view: NSView) -> NSScrollView? {
            if let sv = view as? NSScrollView { return sv }
            for sub in view.subviews {
                if let sv = findScrollView(sub) { return sv }
            }
            return nil
        }
        guard let content = window.contentView, let sv = findScrollView(content) else { return }
        let current = sv.contentView.bounds.origin
        sv.contentView.scroll(to: NSPoint(x: current.x, y: current.y + deltaY))
        sv.reflectScrolledClipView(sv.contentView)
    }

    func close() {
        window.orderOut(nil)
        window.close()
        for (key, value) in savedDefaults { UserDefaults.standard.set(value, forKey: key) }
        CreativePreviewClient.endTesting(previewToken)
        // Planning and 整理 files are written under the project's own folder.
        if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) }
    }

    /// Who would get a key right now, for failure messages.
    var keyboardState: String {
        let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
        guard let planning else { return "responder=\(responder) planning=nil" }
        return "responder=\(responder) ownedByBoard=\(planning.keyboardOwnedByBoard) activeText=\(planning.activeTextBeatID != nil) "
            + "beat=\(planning.selectedBeatID != nil) digest=\(planning.selectedDigestID != nil) "
            + "deletable=\(planning.hasDeletableMaterialSelection) key=\(window.isKeyWindow)"
    }
}
