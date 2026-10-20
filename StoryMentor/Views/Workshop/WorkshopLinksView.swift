import SwiftUI

struct WorkshopLinksView: View {
    let session: WorkshopSession
    let card: WorkshopCard
    let select: (UUID) -> Void
    @State private var showingLinks = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("关联元素").font(.callout.weight(.medium))
                Spacer()
                if card.activeLockID == nil { Button("管理") { showingLinks = true }.disabled(session.busy) }
            }
            if card.links.isEmpty { Text("暂无关联").foregroundStyle(.tertiary) }
            ForEach(card.links) { link in
                if let source = session.card(link.sourceID) {
                    VStack(alignment: .leading, spacing: 4) {
                        Button(source.title) { select(source.id) }.buttonStyle(.link)
                        Text(source.archived ? "已归档" : link.role.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            let incoming = session.document.cards.filter { !$0.archived && $0.links.contains { $0.sourceID == card.id } }
            if !incoming.isEmpty {
                Text("被引用").font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                ForEach(incoming) { source in Button(source.title) { select(source.id) }.buttonStyle(.link) }
            }
        }.font(.callout)
        .sheet(isPresented: $showingLinks) { WorkshopLinkSheet(session: session, cardID: card.id) }
    }
}

private struct WorkshopLinkSheet: View {
    let session: WorkshopSession
    let cardID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var sourceID: UUID?
    @State private var role: WorkshopLinkRole = .related
    @State private var search = ""
    @State private var error = ""
    private var card: WorkshopCard? { session.card(cardID) }
    private var choices: [WorkshopCard] {
        session.document.cards.filter {
            $0.id != cardID && !$0.archived
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("关联故事元素").font(.title2.weight(.semibold))
            if let card {
                ForEach(card.links) { link in
                    HStack {
                        Text(session.card(link.sourceID)?.title ?? "缺失元素")
                        Spacer()
                        Text(link.role.title).foregroundStyle(.secondary)
                        Button("移除") { update(card.links.filter { $0.sourceID != link.sourceID }) }
                    }
                }
            }
            TextField("查找要关联的元素…", text: $search).textFieldStyle(.roundedBorder)
            List(selection: $sourceID) {
                ForEach(choices.filter { source in
                    !(card?.links.contains { $0.sourceID == source.id } ?? false) &&
                    (search.isEmpty || source.title.localizedStandardContains(search))
                }) { source in
                    VStack(alignment: .leading) {
                        Text(source.title)
                        Text(source.area.title + " · " + WorkshopPolicy.state(of: source, in: session.document).title)
                            .font(.caption).foregroundStyle(.secondary)
                    }.tag(source.id)
                }
            }.frame(minHeight: 140)
            Picker("关联方式", selection: $role) {
                ForEach(WorkshopLinkRole.allCases, id: \.self) { item in Text(item.title).tag(item) }
            }
            Text(role == .related ? "可以引用尚在探索的想法，不影响锁定。" : "以确认版本为依据，依据变化时提示你复核。")
                .font(.callout).foregroundStyle(.secondary)
            if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                Button("添加关联") {
                    if let sourceID, let card {
                        update(card.links + [WorkshopLink(sourceID: sourceID, role: role)])
                        self.sourceID = nil
                    }
                }.disabled(sourceID == nil).buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(width: 520, height: 560)
    }
    private func update(_ links: [WorkshopLink]) {
        do { try session.setLinks(cardID, links: links); error = "" }
        catch { self.error = error.localizedDescription }
    }
}
