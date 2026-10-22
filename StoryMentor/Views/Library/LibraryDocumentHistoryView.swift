import AppKit
import SwiftData
import SwiftUI

/// Compares saved prose with a captured live editor. Restoration is an
/// explicit, undoable edit; simply opening history never writes to the paper.
struct LibraryDocumentHistoryView: View {
    let sheet: LibrarySheet
    let editor: LibraryEditorSession
    let model: LibraryWorkspaceModel
    let context: ModelContext
    @Environment(\.dismiss) private var dismiss
    @State private var versions: [LibraryDocumentVersion] = []
    @State private var selectedID: UUID?
    @State private var historicalText = ""
    @State private var selectedHistoryRange = NSRange(location: 0, length: 0)
    @State private var live: LibraryAIEditorSnapshot?
    @State private var error = ""
    @State private var isLoading = true
    @State private var loadedID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("正文历史与恢复").font(.headline)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("自动保存保留最近恢复稿，每分钟记录正文版本。恢复前会保存当前正文，⌘Z 可撤销。")
                .font(.caption).foregroundStyle(.secondary)
            HSplitView {
                List(versions, selection: $selectedID) { version in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(version.createdAt.formatted(date: .abbreviated, time: .standard))
                        Text(version.reason)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(version.id)
                }.frame(minWidth: 200, idealWidth: 230, maxWidth: 300)
                VStack(alignment: .leading, spacing: 6) {
                    Text("保存的版本 · 可选中文字恢复").font(.subheadline)
                    LibraryHistoryTextPreview(text: historicalText, selection: $selectedHistoryRange)
                }.frame(minWidth: 260)
                VStack(alignment: .leading, spacing: 6) {
                    Text("打开历史时的正文").font(.subheadline)
                    LibraryHistoryTextPreview(text: live?.text ?? "", selection: .constant(.init(location: 0, length: 0)))
                }.frame(minWidth: 260)
            }
            if isLoading { ProgressView("正在读取正文历史…").controlSize(.small) }
            if versions.isEmpty && !isLoading {
                Text("这篇文稿还没有历史版本。开始编辑后会自动保留。")
                    .foregroundStyle(.secondary)
            }
            if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if let live, live.selection.length > 0 {
                    Text("局部恢复将替换打开历史前选中的正文。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("局部恢复：先在正文选中要替换的范围，再打开历史。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("恢复所选片段") { restoreSelection() }
                    .disabled(isLoading || loadedID != selectedID || selectedHistoryRange.length == 0 || (live?.selection.length ?? 0) == 0)
                Button("恢复整个版本") { restore(text: historicalText, range: nil) }
                    .disabled(isLoading || loadedID == nil || loadedID != selectedID || live?.text == historicalText)
            }
        }
        .padding(20)
        .frame(minWidth: 960, idealWidth: 1140, minHeight: 620, idealHeight: 760)
        .task { await load() }
        .task(id: selectedID) { await loadSelection() }
    }

    private func load() async {
        do {
            let snapshot = try editor.captureAIContext()
            guard snapshot.sheetID == sheet.id else { throw WorkbenchError.message("当前编辑器已切换到另一篇文稿。") }
            live = snapshot
            versions = try await LibraryDocumentHistory.shared.versions(sheetID: sheet.id)
            selectedID = versions.first?.id
            isLoading = false
        } catch { self.error = error.localizedDescription; isLoading = false }
    }

    private func loadSelection() async {
        guard let id = selectedID, let version = versions.first(where: { $0.id == id }) else { return }
        isLoading = true
        loadedID = nil
        do {
            let text = try await LibraryDocumentHistory.shared.text(for: version)
            guard !Task.isCancelled, selectedID == id else { return }
            historicalText = text
            selectedHistoryRange = NSRange(location: 0, length: 0)
            loadedID = id
            error = ""
            isLoading = false
        } catch {
            guard !Task.isCancelled, selectedID == id else { return }
            self.error = error.localizedDescription; isLoading = false
        }
    }

    private func restoreSelection() {
        guard let live, live.selection.length > 0 else { return }
        do {
            _ = try LibraryAIObjectPolicy.objects(text: historicalText, range: CreativeTextRange(selectedHistoryRange))
            _ = try LibraryAIObjectPolicy.objects(text: live.text, range: live.selection)
            let fragment = (historicalText as NSString).substring(with: selectedHistoryRange)
            restore(text: fragment, range: live.selection)
        } catch { self.error = error.localizedDescription }
    }

    private func restore(text: String, range: CreativeTextRange?) {
        guard let live else { return }
        do {
            try LibraryDocumentHistory.restore(text: text, range: range, snapshot: live,
                editor: editor, sheet: sheet, model: model, context: context)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct LibraryHistoryTextPreview: NSViewRepresentable {
    let text: String
    @Binding var selection: NSRange

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let view = LibraryPreviewTextView.make()
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.font = .systemFont(ofSize: 14)
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        context.coordinator.updating = true
        view.string = text
        view.setSelectedRange(NSRange(location: 0, length: 0))
        context.coordinator.updating = false
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LibraryHistoryTextPreview
        var updating = false
        init(_ parent: LibraryHistoryTextPreview) { self.parent = parent }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let view = notification.object as? NSTextView else { return }
            let range = view.selectedRange()
            let expected = parent.text
            Task { @MainActor [weak self] in
                guard let self, self.parent.text == expected else { return }
                self.parent.selection = range
            }
        }
    }
}
