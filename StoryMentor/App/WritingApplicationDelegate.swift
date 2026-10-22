import AppKit
import SwiftData

/// willTerminate arrives too late to keep a failed save from closing the app.
/// This gate keeps the editors alive until both the database and recovery log
/// have accepted their current committed text.
@MainActor
final class WritingApplicationDelegate: NSObject, NSApplicationDelegate {
    private var isFinishing = false

    /// Markdown files opened from the Finder are shown read only, not imported.
    func application(_ application: NSApplication, open urls: [URL]) {
        MarkdownFileWindows.open(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isFinishing else { return .terminateLater }
        guard let context = WritingTerminationStore.context else { return .terminateNow }
        isFinishing = true
        Task { @MainActor in
            do {
                try WritingTerminationStore.save(context)
                try await LibraryDocumentHistory.shared.drain()
                // Edits made while the background history queue drained must
                // also be saved before replying, without another suspension.
                try WritingTerminationStore.save(context)
                try LibraryDocumentHistory.shared.flush()
                sender.reply(toApplicationShouldTerminate: true)
            } catch {
                sender.reply(toApplicationShouldTerminate: false)
                isFinishing = false
                let alert = NSAlert()
                alert.messageText = "正文尚未全部保存，已保留窗口"
                alert.informativeText = error.localizedDescription + "\n请处理保存问题后再退出；仍可在编辑器中复制或导出正文。"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "回到写作")
                alert.runModal()
            }
        }
        return .terminateLater
    }
}

@MainActor
enum WritingTerminationStore {
    static var context: ModelContext?

    static func save(_ context: ModelContext) throws {
        try LibraryEditorSync.requireCommittedInputBeforeTermination()
        guard !NSApp.windows.contains(where: { window in
            window.contentView.map(hasMarkedInput) == true
                || (window.fieldEditor(false, for: nil) as? NSTextView)?.hasMarkedText() == true
        }) else {
            throw WorkbenchError.message("请先完成或取消当前输入法组字，再退出。尚未确认的候选没有被强制提交。")
        }
        try LibraryEditorSync.publishOpenEditors()
        let projects = try context.fetch(FetchDescriptor<StoryProject>())
        for project in projects {
            ScreenplayEditorSync.flush(projectID: project.id)
            StoryEpisodeStore.captureCurrent(project: project)
        }
        try WorkspaceBackupFlushRegistry.flush()
        LibraryAIWorkspace.shared.flush()
        try context.save()
    }

    private static func hasMarkedInput(_ view: NSView) -> Bool {
        (view as? NSTextView)?.hasMarkedText() == true || view.subviews.contains(where: hasMarkedInput)
    }
}
