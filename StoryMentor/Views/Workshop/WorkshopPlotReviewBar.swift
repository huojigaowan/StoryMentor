import SwiftUI

struct WorkshopPlotReviewBar: View {
    let project: StoryProject
    let session: WorkshopSession
    let card: WorkshopCard
    let text: String
    @Environment(AISettingsStore.self) private var settings
    @State private var showingReport = false
    @State private var preparing = false
    private var receipt: WorkshopPlotReceipt? {
        _ = session.reviewRevision
        let sources = Dictionary(uniqueKeysWithValues: project.episodes.map { ($0.ordinal, $0.id == project.currentEpisode?.id ? project.screenplayText : $0.bodyText) })
        return WorkshopPlotReviewService.receipt(card, text: text, document: session.document, store: session.store, sourceTexts: sources)
    }
    var body: some View {
        HStack(spacing: 12) {
            if session.busyCardID == card.id {
                ProgressView().controlSize(.small)
                Text(session.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            } else {
                Label(receipt == nil ? "剧情尚未检查／检查已过期" : (receipt?.review.passed == true ? "剧情检查通过 · 请审阅" : "剧情待修正／待确认"),
                    systemImage: receipt?.review.passed == true ? "checkmark.shield" : "text.magnifyingglass")
                    .font(.callout).foregroundStyle(receipt?.review.passed == true ? Color.secondary : .orange)
            }
            Spacer()
            if receipt != nil { Button("查看结果") { showingReport = true } }
            Button(preparing ? "准备连接…" : "检查剧情") { check() }
                .disabled(text.isEmpty || preparing || session.busy)
        }.padding(.horizontal, 36).padding(.vertical, 12)
            .sheet(isPresented: $showingReport) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("第\(card.episodeOrdinal)集 · 剧情检查").font(.title2.weight(.semibold))
                    Text("检查绑定当前文本及依据，改稿后需要重查。AI 检查仍需作者判断。").font(.callout).foregroundStyle(.secondary)
                    ScrollView {
                        Text(receipt?.report ?? "文本或依据已变化，请重新检查。")
                            .font(.system(size: 15)).lineSpacing(7).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack { Spacer(); Button("关闭") { showingReport = false }.keyboardShortcut(.cancelAction) }
                }.padding(28).frame(width: 760, height: 620)
            }
    }
    private func check() {
        preparing = true
        Task { @MainActor in
            defer { preparing = false }
            do {
                let configuration = try await settings.readyConfiguration(for: .review)
                ScreenplayEditorSync.flush(projectID: project.id)
                let sources = Dictionary(uniqueKeysWithValues: project.episodes.map { ($0.ordinal, $0.id == project.currentEpisode?.id ? project.screenplayText : $0.bodyText) })
                session.checkPlot(card.id, text: text, sourceTexts: sources, client: DeepSeekClient(configuration: configuration))
            } catch { session.error = error.localizedDescription }
        }
    }
}
