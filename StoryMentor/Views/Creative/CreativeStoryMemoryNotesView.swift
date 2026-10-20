import SwiftUI

private struct CreativeStoryNoteEditing: Identifiable {
    var id: UUID { note.id }
    let note: CreativeStoryNote
    let revision: Int
}

struct CreativeStoryMemoryNotesView: View {
    let projectID: UUID
    let documentID: UUID
    let sources: [CreativeDocumentSnapshot]
    let kind: CreativeStoryNoteKind
    let snapshot: CreativeStoryMemorySnapshot?
    @Binding var draft: String
    @Binding var wholeProject: Bool
    let onSave: ([CreativeStoryNote], Int) -> String?
    let onSaveAsNew: (CreativeStoryNote) -> String?
    @State private var selectedID: UUID?
    @State private var editing: CreativeStoryNoteEditing?
    @State private var errorMessage: String?

    private var notes: [CreativeStoryNote] { snapshot?.notes.filter { $0.kind == kind } ?? [] }
    private var selected: CreativeStoryNote? { notes.first { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kind == .planned ? "记下一句想走的方向，可以随时改变。它会作为后续试写的参考，还不是已经发生的剧情。"
                : "暂时没有答案也可以。记录问题，后续试写可以探索，不会自动变成定案。")
                .font(.callout).foregroundStyle(.secondary)
            HStack(alignment: .top) {
                TextField(kind == .planned ? "例如：让她在晚宴上主动试探父亲" : "例如：她什么时候知道真相？", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...3)
                    .accessibilityLabel("添加\(kind.title)")
                Picker("作用范围", selection: $wholeProject) {
                    Text("全剧").tag(true)
                    Text("当前集").tag(false)
                }.frame(width: 112)
                Button("记下", systemImage: "plus") { add() }
                    .buttonStyle(.glassProminent)
                    .disabled(snapshot == nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if notes.isEmpty {
                ContentUnavailableView(kind == .planned ? "方向可以慢慢生长" : "留一些问题给故事", systemImage: kind == .planned ? "arrow.triangle.branch" : "questionmark.bubble",
                    description: Text("在上方写一句就能保存，不需要填写整套设定。"))
            } else {
                HSplitView {
                    List(selection: $selectedID) {
                        ForEach(notes) { note in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(CreativeStoryMemoryIndex.preview(note.text, limit: 80)).lineLimit(1)
                                Text(scopeTitle(note.scope)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(note.id)
                        }
                    }
                    .listStyle(.sidebar)
                    .frame(minWidth: 220, idealWidth: 280, maxWidth: 360)
                    detail.frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .onChange(of: kind) { _, _ in selectedID = nil; errorMessage = nil }
        .sheet(item: $editing) { item in
            CreativeStoryNoteEditor(note: item.note, sources: sources, onSave: { replacement in
                guard let snapshot else { return "故事记忆尚未载入，请保留输入后重新打开。" }
                var notes = snapshot.notes
                notes.removeAll { $0.id == replacement.id }
                notes.append(replacement)
                return onSave(notes, item.revision)
            }, onSaveAsNew: onSaveAsNew)
        }
        .accessibilityIdentifier("creative.story-memory.notes")
    }

    @ViewBuilder
    private var detail: some View {
        if let selected, let snapshot {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(scopeTitle(selected.scope)).font(.headline).lineLimit(2)
                    Spacer()
                    Button("编辑", systemImage: "pencil") {
                        editing = CreativeStoryNoteEditing(note: selected, revision: snapshot.revision)
                    }
                    Button(role: .destructive) {
                        errorMessage = onSave(snapshot.notes.filter { $0.id != selected.id }, snapshot.revision)
                        if errorMessage == nil { selectedID = nil }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                ScrollView {
                    Text(verbatim: selected.text).textSelection(.enabled).lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 10))
                Text("更改影响之后的请求，不会改写已保存的正文。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.leading, 12)
        } else {
            ContentUnavailableView("选择一条\(kind.title)", systemImage: "text.alignleft",
                description: Text("随时编辑或删除，由你决定它何时进入正文。"))
        }
    }

    private func add() {
        guard let snapshot else { return }
        let note = CreativeStoryNote(projectID: projectID,
            scope: wholeProject ? .project(projectID) : .document(documentID), kind: kind, text: draft)
        errorMessage = onSave(snapshot.notes + [note], snapshot.revision)
        if errorMessage == nil { selectedID = note.id; draft = "" }
    }

    private func scopeTitle(_ scope: CreativeStoryNoteScope) -> String {
        switch scope {
        case .project: return "全剧参考"
        case .document(let id):
            guard let source = sources.first(where: { $0.documentID == id }) else {
                return "原集已不存在 · 不用于其他集"
            }
            return source.title.isEmpty ? "未命名正文" : source.title
        }
    }
}
