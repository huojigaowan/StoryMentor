import AppKit
import SwiftData
import SwiftUI

/// SwiftUI exposes dismissal policy, but no synchronous, throwable save hook
/// before its window is removed. This invisible bridge owns only that boundary.
struct WritingWindowCloseGate: NSViewRepresentable {
    @Environment(\.modelContext) private var modelContext

    func makeCoordinator() -> Coordinator { Coordinator(modelContext: modelContext) }

    func makeNSView(context: Context) -> WindowAttachmentView {
        let view = WindowAttachmentView(frame: .zero)
        view.owner = context.coordinator
        return view
    }

    func updateNSView(_ view: WindowAttachmentView, context: Context) {
        context.coordinator.modelContext = modelContext
        view.owner = context.coordinator
        context.coordinator.attach(to: view.window)
    }

    static func dismantleNSView(_ view: WindowAttachmentView, coordinator: Coordinator) {
        // Cancel the deferred attachment too: it only reaches the owner
        // through this weak view property, never through a captured coordinator.
        view.owner = nil
        coordinator.detach()
    }

    @MainActor
    final class WindowAttachmentView: NSView {
        weak var owner: Coordinator?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            owner?.attach(to: window)
            // SwiftUI may finish installing its own delegate after attaching
            // the content view. Capture that delegate on the next main turn.
            let target = window
            DispatchQueue.main.async { [weak self, weak target] in
                guard let self, let target, self.window === target else { return }
                self.owner?.attach(to: target)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate {
        var modelContext: ModelContext
        private weak var window: NSWindow?
        // NSObject's Objective-C forwarding hooks are nonisolated. Only this
        // weak forwarding pointer is exposed to those hooks; all window and
        // persistence operations remain on the main actor.
        nonisolated(unsafe) private weak var originalDelegate: (any NSWindowDelegate)?
        private var isCheckingClose = false

        init(modelContext: ModelContext) {
            self.modelContext = modelContext
            super.init()
        }

        func attach(to target: NSWindow?) {
            if window !== target {
                detach()
                window = target
            }
            guard let target, target.delegate !== self else { return }
            // A replacement representable must not build a chain of obsolete
            // save gates. It inherits the actual SwiftUI delegate directly.
            if let previous = target.delegate as? Coordinator {
                originalDelegate = previous.originalDelegate
            } else {
                originalDelegate = target.delegate
            }
            target.delegate = self
        }

        func detach() {
            if let window, window.delegate === self {
                window.delegate = originalDelegate
            }
            window = nil
            originalDelegate = nil
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard !isCheckingClose else { return false }
            isCheckingClose = true
            defer { isCheckingClose = false }
            do {
                // The store publishes every open editor. This deliberately
                // also refuses closure while another window has marked input.
                try WritingTerminationStore.save(modelContext)
                try LibraryDocumentHistory.shared.flush()
            } catch {
                let alert = NSAlert()
                alert.messageText = "正文尚未全部保存，已保留窗口"
                alert.informativeText = error.localizedDescription
                    + "\n请处理保存问题后再关闭；仍可在编辑器中复制或导出正文。"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "回到写作")
                alert.runModal()
                return false
            }
            return originalDelegate?.windowShouldClose?(sender) ?? true
        }

        // NSWindow checks optional delegate selectors when assigning its
        // delegate, including notification callbacks. Preserve the original
        // delegate's complete selector surface, not just windowShouldClose.
        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || originalDelegate?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
            if let originalDelegate, originalDelegate.responds(to: selector) { return originalDelegate }
            return super.forwardingTarget(for: selector)
        }
    }
}
