import SwiftUI

struct WorkshopDetailsView: View {
    let session: WorkshopSession
    let card: WorkshopCard
    let select: (UUID) -> Void
    let sourceText: (Int) -> String
    @State private var history: WorkshopLockVersion?
    @State private var showingPrompts = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("元素详情").font(.headline)
                VStack(alignment: .leading, spacing: 10) {
                    Text(card.area.title).font(.callout).foregroundStyle(.secondary)
                    WorkshopStateLabel(state: WorkshopPolicy.state(of: card, in: session.document))
                    if card.area.usesEpisode {
                        if card.activeLockID == nil {
                            TextField("所属集数", value: Binding(get: { card.episodeOrdinal }, set: { ordinal in
                                do { try session.edit(card.id, ordinal: ordinal, sourceText: sourceText(ordinal)); session.error = "" }
                                catch { session.error = error.localizedDescription }
                            }), format: .number).disabled(session.busy)
                        } else { Text("第\(card.episodeOrdinal)集").font(.callout) }
                    }
                }
                Divider()
                WorkshopLinksView(session: session, card: card, select: select)
                if !card.versions.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("确认历史").font(.callout.weight(.medium))
                        ForEach(card.versions.reversed()) { version in
                            Button { history = version } label: {
                                HStack {
                                    Text("第\(version.number)版")
                                    Spacer()
                                    Text(version.createdAt.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain).font(.callout)
                        }
                    }
                }
                Divider()
                Button("写作提示", systemImage: "lightbulb") { showingPrompts.toggle() }
                    .buttonStyle(.plain).font(.callout).foregroundStyle(.secondary)
                if showingPrompts {
                    Text(card.area.question).font(.callout).lineSpacing(5)
                    Text(card.area.template).font(.callout).foregroundStyle(.secondary).lineSpacing(5)
                }
            }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(item: $history) { version in
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("第\(version.number)版 · \(version.title)").font(.title3.weight(.medium))
                    Spacer()
                    Button("关闭") { history = nil }
                }
                ScrollView { WorkshopReadingText(text: version.text).padding(.vertical, 16) }
            }.padding(28).frame(width: 700, height: 580)
        }
    }
}
