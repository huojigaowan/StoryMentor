import SwiftData
import SwiftUI

nonisolated struct WritingReviewCapture: Sendable {
    let snapshot: UnifiedDocumentSnapshot
    let selection: CreativeTextRange
}

/// The callbacks keep the review UI independent of the document's editor.
/// Screenplay adapters can supply the same capture/apply contract.
struct WritingReviewNotesView: View {
    let reference: UnifiedDocumentReference
    let store: LockedBundleStore
    let capture: @MainActor () throws -> WritingReviewCapture
    let apply: @MainActor (WritingReviewCapture, CreativeTextRange, String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var document = WritingReviewNotesDocument()
    @State private var current: WritingReviewCapture?
    @State private var selectedID: UUID?
    @State private var comment = ""
    @State private var error = ""
    @State private var status = ""
    @State private var isChecking = false
    @State private var showsResolved = false

    init(reference: UnifiedDocumentReference, store: LockedBundleStore,
         capture: @escaping @MainActor () throws -> WritingReviewCapture,
         apply: @escaping @MainActor (WritingReviewCapture, CreativeTextRange, String) throws -> Void) {
        self.reference = reference; self.store = store; self.capture = capture; self.apply = apply
    }

    init(sheet: LibrarySheet, editor: LibraryEditorSession, model: LibraryWorkspaceModel, context: ModelContext) {
        let reference = UnifiedDocumentReference(kind: .librarySheet, documentID: sheet.id,
                                                projectID: sheet.group?.root.id ?? sheet.id)
        // A document's own vault survives moves between projects, like its AI
        // trials; it is included in the workspace's Projects backup tree.
        let root = AppRuntime.usesIsolatedData
            ? LibraryDocumentHistory.shared.root.appendingPathComponent("ReviewNotes/" + sheet.id.uuidString)
            : ApplicationDataLocation.currentRoot.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/Projects/" + sheet.id.uuidString)
        self.init(reference: reference, store: LockedBundleStore(root: root), capture: {
            let live = try editor.captureAIContext()
            guard live.sheetID == sheet.id else { throw WorkbenchError.message("编辑器已切换，请回到原文稿。") }
            return WritingReviewCapture(snapshot: UnifiedDocumentSnapshot(reference: reference, title: sheet.title,
                text: live.text, updatedAt: sheet.updatedAt), selection: live.selection)
        }, apply: { captured, range, replacement in
            let snapshot = LibraryAIEditorSnapshot(sheetID: sheet.id, text: captured.snapshot.text, selection: captured.selection)
            try LibraryDocumentHistory.restore(text: replacement, range: range, snapshot: snapshot,
                editor: editor, sheet: sheet, model: model, context: context)
        })
    }

    private var visibleNotes: [WritingReviewNote] {
        document.notes.filter { showsResolved || !$0.isResolved }.sorted { $0.createdAt > $1.createdAt }
    }
    private var selected: WritingReviewNote? { document.notes.first { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("校对与批注").font(.headline)
                Spacer()
                Button("刷新") { refresh() }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("批注单独保存，不插入正文。本地校对只检查重复字、标点配对和全半角，建议由你逐项决定。")
                .font(.caption).foregroundStyle(.secondary)
            HSplitView {
                VStack(alignment: .leading) {
                    Toggle("显示已解决", isOn: $showsResolved)
                    List(visibleNotes, selection: $selectedID) { note in
                        VStack(alignment: .leading, spacing: 5) {
                            Label(note.kind == .comment ? "批注" : "校对建议", systemImage: note.isResolved ? "checkmark.circle" : "text.bubble")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(note.anchor.quote).lineLimit(2)
                            Text(note.body).font(.caption).lineLimit(2)
                        }.tag(note.id)
                    }
                }.frame(minWidth: 220, idealWidth: 280)
                VStack(alignment: .leading, spacing: 12) {
                    if let note = selected, let current {
                        let location = note.anchor.locate(in: current.snapshot.text, sourceHash: current.snapshot.sourceHash)
                        Text(location.title).font(.caption).foregroundStyle(location.range == nil ? .orange : .secondary)
                        Text(note.anchor.quote).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Text(note.body).textSelection(.enabled)
                        if let replacement = note.suggestedReplacement {
                            Text("建议改为：" + replacement).font(.body).textSelection(.enabled)
                            Button("采用这条建议") { applySuggestion(note) }
                                .disabled(note.isResolved || location.range == nil)
                        }
                        HStack {
                            Button(note.isResolved ? "重新打开" : "标记已解决") { toggleResolved(note) }
                            Button("关联当前正文选区") { reanchor(note) }
                                .disabled(current.selection.length == 0 || note.kind == .proofreading)
                        }
                        if location.range == nil {
                            Text("不会猜测位置或改写正文。批注可重新关联你明确选中的原句；校对建议需重新检查。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text("选择一条批注或校对建议查看原句。").foregroundStyle(.secondary)
                    }
                    Spacer()
                }.padding(12).frame(minWidth: 380)
            }
            HStack(alignment: .top) {
                TextField("给当前正文选区添加批注", text: $comment, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(2...4)
                Button("添加批注") { addComment() }
                    .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (current?.selection.length ?? 0) == 0)
                Button(isChecking ? "正在检查…" : "检查本文") { Task { await check() } }
                    .disabled(isChecking)
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
            if !error.isEmpty { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }
        .padding(20).frame(minWidth: 820, idealWidth: 1000, minHeight: 560, idealHeight: 680)
        .onAppear { refresh() }
    }

    private func refresh() {
        do {
            let value = try capture()
            guard value.snapshot.reference.id == reference.id else { throw WorkbenchError.message("当前文档已切换。") }
            current = value
            document = try WritingReviewNotesService.load(reference: reference, store: store)
            error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func commit(_ next: WritingReviewNotesDocument) throws {
        document = try WritingReviewNotesService.save(next, reference: reference, store: store)
    }

    private func addComment() {
        do {
            let value = try capture()
            guard value.snapshot.reference.id == reference.id else { throw WorkbenchError.message("当前文档已切换。") }
            let anchor = try WritingTextAnchor.capture(text: value.snapshot.text, range: value.selection, sourceHash: value.snapshot.sourceHash)
            let note = WritingReviewNote(reference: reference, anchor: anchor, body: comment)
            var next = document; next.notes.append(note)
            try commit(next)
            selectedID = note.id; current = value; comment = ""; error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func toggleResolved(_ note: WritingReviewNote) {
        do {
            var next = document
            guard let index = next.notes.firstIndex(where: { $0.id == note.id }) else { return }
            next.notes[index].isResolved.toggle(); next.notes[index].updatedAt = .now
            try commit(next); error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func reanchor(_ note: WritingReviewNote) {
        do {
            let value = try capture()
            guard value.snapshot.reference.id == reference.id, note.kind == .comment else { return }
            let anchor = try WritingTextAnchor.capture(text: value.snapshot.text, range: value.selection, sourceHash: value.snapshot.sourceHash)
            var next = document
            guard let index = next.notes.firstIndex(where: { $0.id == note.id }) else { return }
            next.notes[index].anchor = anchor; next.notes[index].updatedAt = .now
            try commit(next); current = value; error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func check() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        do {
            let value = try capture()
            let suggestions = try await Task.detached(priority: .utility) {
                try WritingReviewNotesService.suggestions(in: value.snapshot)
            }.value
            let latest = try capture()
            guard latest.snapshot.reference.id == reference.id, latest.snapshot.sourceHash == value.snapshot.sourceHash else {
                throw WorkbenchError.message("检查期间正文已变化，请按当前文字重新检查。")
            }
            var next = document
            func key(_ note: WritingReviewNote) -> String {
                note.anchor.sourceHash + ":" + String(note.anchor.originalRange.location) + ":" + note.body
            }
            let existing = Set(next.notes.filter { $0.kind == .proofreading }.map(key))
            next.notes.append(contentsOf: suggestions.filter { !existing.contains(key($0)) })
            try commit(next); current = latest; error = ""
            status = suggestions.count == WritingReviewNotesService.maximumSuggestions
                ? "本次显示前 200 条建议，处理后可继续检查；这不代表已完成全篇语言审校。"
                : "本次发现 \(suggestions.count) 条可核对建议；规则检查不评价作品质量。"
        } catch { self.error = error.localizedDescription }
    }

    private func applySuggestion(_ note: WritingReviewNote) {
        do {
            let value = try capture()
            guard value.snapshot.reference.id == reference.id, !note.isResolved,
                  let replacement = note.suggestedReplacement,
                  let range = note.anchor.locate(in: value.snapshot.text, sourceHash: value.snapshot.sourceHash).range else {
                throw WorkbenchError.message("原句或位置已变化，请刷新并重新检查，正文没有改动。")
            }
            try apply(value, range, replacement)
            var next = document
            if let index = next.notes.firstIndex(where: { $0.id == note.id }) {
                next.notes[index].isResolved = true; next.notes[index].updatedAt = .now
            }
            do { try commit(next) }
            catch { throw WorkbenchError.message("正文建议已采用，⌘Z 可撤销；批注状态未能保存：" + error.localizedDescription) }
            current = try capture(); status = "已采用这条建议，⌘Z 可以撤销。"; error = ""
        } catch { self.error = error.localizedDescription }
    }
}
