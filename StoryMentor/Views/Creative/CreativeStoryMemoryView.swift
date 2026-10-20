import SwiftUI

private enum CreativeStoryMemoryTab: String, CaseIterable, Identifiable {
    case written, planned, question
    var id: Self { self }
    var title: String {
        switch self {
        case .written: "已写正文"
        case .planned: "未来计划"
        case .question: "尚未决定"
        }
    }
    var noteKind: CreativeStoryNoteKind? {
        switch self {
        case .written: nil
        case .planned: .planned
        case .question: .question
        }
    }
}

/// An on-demand shelf over the opening screenplay snapshot and explicit author notes.
struct CreativeStoryMemoryView: View {
    let projectID: UUID
    let documentID: UUID
    let sources: [CreativeDocumentSnapshot]
    let store: LockedBundleStore
    let onOpenSource: (CreativeEvidenceReaderRequest) -> Void
    var onUnrecordedInputChanged: (Bool) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var tab: CreativeStoryMemoryTab = .written
    @State private var snapshot: CreativeStoryMemorySnapshot?
    @State private var drafts: [CreativeStoryNoteKind: String] = [:]
    @State private var draftScopes: [CreativeStoryNoteKind: Bool] = [:]
    @State private var errorMessage: String?
    @State private var confirmingDiscard = false

    private var hasUnrecordedInput: Bool {
        drafts.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("故事记忆").font(.title2)
                    Text("查阅写下的戏，计划与问题由你决定。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新", systemImage: "arrow.clockwise") { reload() }
                    .help("载入其他窗口保存的计划和问题；当前输入会保留")
                Button("完成") {
                    if hasUnrecordedInput { confirmingDiscard = true }
                    else { dismiss() }
                }.keyboardShortcut(.cancelAction)
            }
            Picker("查看故事记忆", selection: $tab) {
                ForEach(CreativeStoryMemoryTab.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.segmented)
            if let kind = tab.noteKind {
                CreativeStoryMemoryNotesView(projectID: projectID, documentID: documentID,
                    sources: sources, kind: kind, snapshot: snapshot,
                    draft: Binding(get: { drafts[kind] ?? "" }, set: { drafts[kind] = $0 }),
                    wholeProject: Binding(get: { draftScopes[kind] ?? true }, set: { draftScopes[kind] = $0 }),
                    onSave: save, onSaveAsNew: saveAsNew)
            } else {
                CreativeStoryMemorySourcesView(sources: sources, documentID: documentID,
                    onOpenSource: onOpenSource)
            }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .padding(20)
        .frame(minWidth: 720, idealWidth: 840, minHeight: 520, idealHeight: 620)
        .writingToolsBehavior(.disabled)
        .interactiveDismissDisabled(hasUnrecordedInput)
        .onChange(of: hasUnrecordedInput, initial: true) { _, hasInput in
            onUnrecordedInputChanged(hasInput)
        }
        .alert("还有未记下的文字", isPresented: $confirmingDiscard) {
            Button("继续记下", role: .cancel) {
                tab = drafts[.planned]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? .planned : .question
            }
            Button("清空并完成", role: .destructive) {
                drafts = [:]
                dismiss()
            }
        } message: {
            Text("输入保留在“未来计划”或“尚未决定”中。先点击“记下”保存，或明确清空后完成；未记下的文字不会提供给 AI。")
        }
        .task(id: projectID) { reload() }
        .accessibilityIdentifier("creative.story-memory")
    }

    private func reload() {
        do {
            snapshot = try CreativeStoryMemoryStore.load(projectID: projectID, store: store)
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    /// Return an error to the editor as well, so a child sheet always keeps failed input visible.
    private func save(_ notes: [CreativeStoryNote], _ expectedRevision: Int) -> String? {
        do {
            let update = CreativeStoryMemorySnapshot(projectID: projectID,
                revision: expectedRevision, notes: notes)
            snapshot = try CreativeStoryMemoryStore.save(update, store: store, expectedRevision: expectedRevision)
            errorMessage = nil
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Conflict recovery is an explicit new note; it never replaces the other window's edit.
    private func saveAsNew(_ note: CreativeStoryNote) -> String? {
        do {
            let latest = try CreativeStoryMemoryStore.load(projectID: projectID, store: store)
            let copy = CreativeStoryNote(projectID: projectID, scope: note.scope, kind: note.kind, text: note.text)
            return save(latest.notes + [copy], latest.revision)
        } catch { return error.localizedDescription }
    }
}
