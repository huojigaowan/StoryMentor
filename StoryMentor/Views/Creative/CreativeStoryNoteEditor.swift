import SwiftUI

struct CreativeStoryNoteEditor: View {
    let note: CreativeStoryNote
    let sources: [CreativeDocumentSnapshot]
    let onSave: (CreativeStoryNote) -> String?
    let onSaveAsNew: (CreativeStoryNote) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var scope: CreativeStoryNoteScope
    @State private var kind: CreativeStoryNoteKind
    @State private var errorMessage: String?

    init(note: CreativeStoryNote, sources: [CreativeDocumentSnapshot],
         onSave: @escaping (CreativeStoryNote) -> String?,
         onSaveAsNew: @escaping (CreativeStoryNote) -> String?) {
        self.note = note
        self.sources = sources
        self.onSave = onSave
        self.onSaveAsNew = onSaveAsNew
        _text = State(initialValue: note.text)
        _scope = State(initialValue: note.scope)
        _kind = State(initialValue: note.kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑故事记忆").font(.title2)
            HStack {
                Picker("类型", selection: $kind) {
                    ForEach(CreativeStoryNoteKind.allCases) { value in Text(value.title).tag(value) }
                }
                Picker("作用范围", selection: $scope) {
                    Text("全剧").tag(CreativeStoryNoteScope.project(note.projectID))
                    ForEach(sources, id: \.documentID) { source in
                        Text(source.title.isEmpty ? "未命名正文" : source.title)
                            .tag(CreativeStoryNoteScope.document(source.documentID))
                    }
                    if case .document(let id) = note.scope, !sources.contains(where: { $0.documentID == id }) {
                        Text("原集已不存在").tag(note.scope)
                    }
                }
            }
            TextEditor(text: $text)
                .font(.body).frame(minHeight: 180)
                .accessibilityLabel("故事计划或尚未决定的问题")
            Text("计划可以改变，问题可以暂不回答；两者都不代表已经写进正文。")
                .font(.caption).foregroundStyle(.secondary)
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                Button("将我的输入另存为新条目") { persist(asNew: true) }
                    .help("重新载入最新记忆后，添加一条新记录；保留另一窗口已经保存的内容")
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { persist(asNew: false) }
                    .buttonStyle(.glassProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(minWidth: 560, idealWidth: 620, minHeight: 360, idealHeight: 430)
        .writingToolsBehavior(.disabled)
        .interactiveDismissDisabled()
    }

    private func persist(asNew: Bool) {
        let replacement = CreativeStoryNote(id: note.id, projectID: note.projectID, scope: scope,
            kind: kind, text: text, createdAt: note.createdAt, updatedAt: max(.now, note.updatedAt))
        errorMessage = asNew ? onSaveAsNew(replacement) : onSave(replacement)
        if errorMessage == nil { dismiss() }
    }
}
