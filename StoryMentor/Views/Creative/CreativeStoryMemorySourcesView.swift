import SwiftUI

struct CreativeStoryMemorySourcesView: View {
    let sources: [CreativeDocumentSnapshot]
    let documentID: UUID
    let onOpenSource: (CreativeEvidenceReaderRequest) -> Void
    @State private var entries: [CreativeStorySceneReference] = []
    @State private var selectedID: String?
    @State private var query = ""
    @State private var errorMessage: String?
    @State private var isLoading = false

    private var sourceSignature: String {
        sources.map { "\($0.documentID.uuidString):\($0.contentHash):\($0.title)" }.joined(separator: "\n")
    }
    private var selected: CreativeStorySceneReference? { filtered.first { $0.id == selectedID } }
    private var filtered: [CreativeStorySceneReference] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in
            if entry.documentTitle.localizedStandardContains(needle) || entry.heading.localizedStandardContains(needle) { return true }
            guard let source = sources.first(where: { $0.documentID == entry.documentID }),
                  let text = try? CreativeStoryMemoryIndex.text(for: entry, source: source) else { return false }
            return text.localizedStandardContains(needle)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按场查阅打开时的全剧正文快照，包含手写和已采用的内容。重新打开故事记忆可获取最新正文。")
                .font(.callout).foregroundStyle(.secondary)
            TextField("搜索场景、对白或动作", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("搜索已写正文全文")
            if isLoading {
                ProgressView("整理正文目录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView("正文来源已变化", systemImage: "arrow.clockwise",
                    description: Text(errorMessage))
            } else if entries.isEmpty {
                ContentUnavailableView("故事还没开场", systemImage: "text.book.closed",
                    description: Text("写下或采用第一段正文后，它会出现在这里。"))
            } else if filtered.isEmpty {
                ContentUnavailableView("没有找到原文", systemImage: "magnifyingglass",
                    description: Text("搜索包含所有场次的完整正文，试试其他词。"))
            } else {
                HSplitView {
                    List(selection: $selectedID) {
                        ForEach(filtered) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.heading).lineLimit(1)
                                Text("\(entry.documentTitle) · \(entry.preview)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(entry.id)
                        }
                    }
                    .listStyle(.sidebar)
                    .frame(minWidth: 220, idealWidth: 280, maxWidth: 360)
                    sourceDetail.frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .task(id: sourceSignature) { await rebuild() }
        .accessibilityIdentifier("creative.story-memory.sources")
    }

    @ViewBuilder
    private var sourceDetail: some View {
        if let selected, let source = sources.first(where: { $0.documentID == selected.documentID }),
           let text = try? CreativeStoryMemoryIndex.text(for: selected, source: source) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(selected.documentTitle).font(.headline).lineLimit(2)
                    Spacer()
                    Button("打开原文", systemImage: "doc.text.magnifyingglass") {
                        do {
                            let evidence = try CreativeStoryMemoryIndex.evidence(for: selected, source: source)
                            onOpenSource(CreativeEvidenceReaderRequest(evidence: evidence, source: source,
                                contextLabel: "打开时正文快照 · 重新打开可获取最新正文"))
                        } catch { errorMessage = error.localizedDescription }
                    }
                }
                ScrollView {
                    Text(verbatim: text)
                        .font(.system(.body, design: .monospaced)).lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                }
                .background(.background, in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(.leading, 12)
        } else {
            ContentUnavailableView("选一场阅读", systemImage: "text.alignleft",
                description: Text("这里显示打开时的原文快照；重新打开故事记忆可获取最新正文。"))
        }
    }

    private func rebuild() async {
        let oldSelection = selected
        let captured = sources
        isLoading = true
        errorMessage = nil
        let work = Task.detached(priority: .userInitiated) {
            try CreativeStoryMemoryIndex.scenes(in: captured)
        }
        do {
            let next = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: { work.cancel() }
            try Task.checkCancellation()
            entries = next
            selectedID = next.first(where: {
                $0.documentID == oldSelection?.documentID && $0.range.location == oldSelection?.range.location
            })?.id ?? next.first(where: { $0.documentID == documentID })?.id ?? next.first?.id
            isLoading = false
        } catch is CancellationError {
            // A newer snapshot starts its own task; never publish an obsolete index.
        } catch {
            guard !Task.isCancelled else { return }
            entries = []
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }
}
