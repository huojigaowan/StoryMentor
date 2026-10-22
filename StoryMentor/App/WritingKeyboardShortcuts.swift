import AppKit
import SwiftUI

private struct WritingShortcutsSuspendedKey: FocusedValueKey {
    typealias Value = Bool
}

extension FocusedValues {
    /// An in-window search/command overlay owns its keyboard until dismissed.
    var writingShortcutsSuspended: Bool? {
        get { self[WritingShortcutsSuspendedKey.self] }
        set { self[WritingShortcutsSuspendedKey.self] = newValue }
    }
}

/// Keyboard equivalents for actions whose visible controls live on the page.
/// One invisible bridge belongs to each writing window; it adds no menu items.
@MainActor
struct WritingKeyboardShortcuts: View {
    @FocusedValue(\.materialActions) private var material
    @FocusedValue(\.authoringActions) private var paper
    @FocusedValue(\.screenplayEditorActions) private var editor
    @FocusedValue(\.screenplayPlanningActions) private var planning
    @FocusedValue(\.screenplayViewActions) private var script
    @FocusedValue(\.writingShortcutsSuspended) private var suspended

    var body: some View {
        WritingKeyMonitor(handle: handle)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard suspended != true else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.contains(.command), !flags.contains(.control) else { return false }
        var key = (event.charactersIgnoringModifiers ?? "").lowercased()
        // Shift preserves letter case and changes this punctuation key on
        // common keyboard layouts. Compare the intended shortcut consistently.
        if flags.contains(.shift), key == "|" { key = "\\" }

        let authoring = material ?? paper
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, flags == .command {
            guard let authoring, authoring.isPreviewing ? authoring.canKeep : (authoring.isComposing || authoring.canStroke || authoring.canGlance) else { return false }
            authoring.primary()
            return true
        }
        if isReturn, flags == [.command, .option] {
            guard let authoring, authoring.canKeepOnlyHere else { return false }
            authoring.keepOnlyHere()
            return true
        }
        if key == ".", flags == .command {
            guard let authoring, authoring.canDismiss else { return false }
            authoring.dismiss()
            return true
        }
        if key == "i", flags == [.command, .option] {
            guard let authoring else { return false }
            authoring.togglePanel()
            return true
        }
        if flags == [.command, .option], let digit = Int(key), (1...ScreenplayPlanningMode.allCases.count).contains(digit) {
            guard let planning else { return false }
            let modes = ScreenplayPlanningMode.allCases
            guard modes.indices.contains(digit - 1) else { return false }
            planning.setMode(modes[digit - 1])
            return true
        }
        if key == "e", flags == .command {
            guard let editor, editor.canEdit else { return false }
            editor.customizeElements()
            return true
        }
        if (key == "+" && (flags == .command || flags == [.command, .shift]))
            || (key == "=" && flags == [.command, .shift]) {
            guard let script, script.zoom < 3 else { return false }
            script.setZoom(min(3, script.zoom + 0.25))
            return true
        }
        if key == "-", flags == .command {
            guard let script, script.zoom > 0.5 else { return false }
            script.setZoom(max(0.5, script.zoom - 0.25))
            return true
        }
        // Element shortcuts, printing, undo, clipboard and tab cycling keep
        // their existing native responder/menu routes.
        return false
    }
}

@MainActor
private struct WritingKeyMonitor: NSViewRepresentable {
    let handle: @MainActor (NSEvent, NSWindow) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.setAccessibilityElement(false)
        context.coordinator.host = view
        context.coordinator.handle = handle
        context.coordinator.install()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.host = nsView
        context.coordinator.handle = handle
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    static func textView(in responder: NSResponder?) -> NSTextView? {
        var next = responder
        while let current = next {
            if let text = current as? NSTextView { return text }
            next = current.nextResponder
        }
        return nil
    }

    final class Coordinator {
        weak var host: NSView?
        var handle: (@MainActor (NSEvent, NSWindow) -> Bool)?
        private var monitor: Any?

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let consumed = MainActor.assumeIsolated { self?.receive(event) ?? false }
                return consumed ? nil : event
            }
        }

        private func receive(_ event: NSEvent) -> Bool {
            guard let window = host?.window, window === NSApp.keyWindow,
                  event.windowNumber == window.windowNumber else { return false }
            guard window.attachedSheet == nil, window.sheetParent == nil, NSApp.modalWindow == nil else { return false }
            if let input = window.firstResponder as? any NSTextInputClient, input.hasMarkedText() { return false }
            if let text = WritingKeyMonitor.textView(in: window.firstResponder), text.hasMarkedText() { return false }
            if let field = window.fieldEditor(false, for: nil) as? NSTextView, field.hasMarkedText() { return false }
            return handle?(event, window) ?? false
        }

        func teardown() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            handle = nil
            host = nil
        }
    }
}
