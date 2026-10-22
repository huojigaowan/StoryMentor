import SwiftUI

/// One open 正文整理 entry as the 资料 panel lists it.
nonisolated struct StoryDigestEntry: Identifiable, Equatable {
    nonisolated enum Kind: Equatable {
        case item(StoryDigestItem)
        case conflict(StoryDigestConflict)
    }

    let kind: Kind
    let episodeID: UUID
    let episodeLabel: String
    /// The episode changed after this was written; it may no longer hold.
    let isStale: Bool

    var id: UUID {
        switch kind {
        case .item(let item): item.id
        case .conflict(let conflict): conflict.id
        }
    }

    var title: String {
        switch kind {
        case .item(let item): item.title
        case .conflict(let conflict): "与「\(conflict.materialTitle)」不一致"
        }
    }

    var text: String {
        switch kind {
        case .item(let item): item.text
        case .conflict(let conflict): conflict.explanation
        }
    }

    var quote: String? {
        switch kind {
        case .item(let item): item.quote
        case .conflict(let conflict): conflict.quote
        }
    }

    /// The table columns a suggestion fills or changes; empty for free text.
    var fields: [StoryDigestField] {
        if case .item(let item) = kind { return item.columns }
        return []
    }
}

/// Suggestions about something the 资料 does not have yet, gathered across
/// episodes by group and name: one row, and one entry if the author makes it.
nonisolated struct StoryDigestCluster: Identifiable, Equatable {
    let group: StoryMaterialGroup
    let title: String
    let entries: [StoryDigestEntry]

    /// The first suggestion's ID stands for the whole cluster.
    var id: UUID { entries[0].id }
    var episodeLabels: String { entries.map(\.episodeLabel).joined(separator: "、") }
    var isStale: Bool { entries.contains(where: \.isStale) }
}

/// 正文整理 as the 节拍板 and its 资料 panel show it: news about entries the author has,
/// clusters of things it does not have yet, and conflicts.
nonisolated struct StoryDigestResolution: Equatable {
    var notesByEntry: [UUID: [StoryDigestEntry]] = [:]
    var newByGroup: [StoryMaterialGroup: [StoryDigestCluster]] = [:]
    var conflicts: [StoryDigestEntry] = []

    func cluster(id: UUID) -> StoryDigestCluster? {
        newByGroup.values.joined().first { $0.id == id }
    }

    /// The entry that holds a suggestion as news, if any.
    func entry(holding id: UUID) -> UUID? {
        notesByEntry.first { $0.value.contains { $0.id == id } }?.key
    }
}

nonisolated enum StoryDigestPresentation {
    /// Titles too general to say which entry they mean. They never match by
    /// name; the model has to name the entry.
    static let ambiguousTitles: Set<String> = ["她", "他", "它", "她们", "他们", "我", "你", "某人", "男人", "女人"]

    static func normalized(_ title: String) -> String {
        title.lowercased().filter { !$0.isWhitespace }
    }

    /// Every open suggestion finds its place: the entry the model named
    /// first, an entry of the same group and name second, a new cluster otherwise.
    static func resolve(_ digests: [StoryDigest], beats: [ScreenplayBeat], texts: [UUID: String],
                        search: String = "") -> StoryDigestResolution {
        let found = entries(digests, texts: texts, search: search)
        let materials = beats.filter { $0.templateArea != nil }
        let ids = Set(materials.map(\.id))
        var byName: [String: [ScreenplayBeat]] = [:]
        for beat in materials {
            byName[normalized(beat.title), default: []].append(beat)
        }
        var resolution = StoryDigestResolution(conflicts: found.conflicts)
        var clusters: [String: [StoryDigestEntry]] = [:]
        var order: [String] = []
        for group in StoryMaterialGroup.allCases {
            for entry in found.items[group] ?? [] {
                guard case .item(let item) = entry.kind else { continue }
                if let target = item.targetID, ids.contains(target) {
                    resolution.notesByEntry[target, default: []].append(entry)
                    continue
                }
                // 主题 and 情节 are one table each: news for it, whatever the title.
                if let pillar = group.pillar, pillar.isSingle,
                   let only = materials.first(where: { $0.templateArea?.pillar == pillar }) {
                    resolution.notesByEntry[only.id, default: []].append(entry)
                    continue
                }
                let name = normalized(item.title)
                let key = "\(group.rawValue)|\(name)"
                let matches = (byName[name] ?? []).filter {
                    item.group.canRegroup(to: $0.templateArea?.formerShelf ?? .plot)
                }
                if !ambiguousTitles.contains(name), matches.count == 1 {
                    resolution.notesByEntry[matches[0].id, default: []].append(entry)
                    continue
                }
                if clusters[key] == nil { order.append(key) }
                clusters[key, default: []].append(entry)
            }
        }
        for key in order {
            guard let members = clusters[key], case .item(let first) = members[0].kind else { continue }
            resolution.newByGroup[first.group.canonical, default: []]
                .append(StoryDigestCluster(group: first.group.canonical, title: first.title, entries: members))
        }
        return resolution
    }

    /// Open entries only: adopted and dismissed ones stay in the file but
    /// leave the page. `texts` is each episode's current text, for staleness.
    static func entries(_ digests: [StoryDigest], texts: [UUID: String], search: String = "")
        -> (items: [StoryMaterialGroup: [StoryDigestEntry]], conflicts: [StoryDigestEntry]) {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ entry: StoryDigestEntry) -> Bool {
            query.isEmpty || entry.title.localizedStandardContains(query) || entry.text.localizedStandardContains(query)
                || (entry.quote?.localizedStandardContains(query) ?? false)
        }
        var items: [StoryMaterialGroup: [StoryDigestEntry]] = [:]
        var conflicts: [StoryDigestEntry] = []
        for digest in digests.sorted(by: { $0.episodeOrdinal < $1.episodeOrdinal }) {
            // An episode that no longer exists has nothing current to compare with.
            // 整理全剧 read the whole story at one moment; it is never shown as stale.
            let stale: Bool
            if digest.isWholeStory { stale = false }
            else if let text = texts[digest.id] { stale = !digest.isCurrent(for: text) }
            else { continue }
            for item in digest.items where item.isOpen {
                let entry = StoryDigestEntry(kind: .item(item), episodeID: digest.id,
                                             episodeLabel: digest.label, isStale: stale)
                if matches(entry) { items[item.group.canonical, default: []].append(entry) }
            }
            for conflict in digest.conflicts where !conflict.dismissed {
                let entry = StoryDigestEntry(kind: .conflict(conflict), episodeID: digest.id,
                                             episodeLabel: digest.label, isStale: stale)
                if matches(entry) { conflicts.append(entry) }
            }
        }
        return (items, conflicts)
    }
}

/// 正文整理 in one small menu: what it is doing, whether it runs by itself,
/// and 整理本集.
struct StoryDigestMenu: View {
    let coordinator: StoryDigestCoordinator
    let projectID: UUID
    let canRunNow: Bool
    let runNow: () -> Void
    let runWholeStory: () -> Void
    /// Opens what 正文整理 found that no 资料 card has yet, and its conflicts.
    var review: (() -> Void)?
    var pending = 0

    private var isRunning: Bool { coordinator.runningProjectID == projectID }
    private var failed: Bool { coordinator.failedByProject[projectID] == true }

    var body: some View {
        @Bindable var coordinator = coordinator
        Menu {
            Text(statusText)
            Divider()
            if let review {
                Button(pending > 0 ? "查看整理结果（\(pending)）" : "查看整理结果", action: review)
                    .help("正文整理找到、资料里还没有的人物和内容，以及与资料不一致的原句")
                Divider()
            }
            Toggle("自动整理改过的集", isOn: $coordinator.isAutomatic)
            Button("现在整理本集", action: runNow)
                .disabled(!canRunNow || coordinator.runningEpisodeID != nil)
            Button("整理全剧到三张表", action: runWholeStory)
                .disabled(coordinator.runningEpisodeID != nil)
                .help("把各集正文（正文还空着时用导入的原稿）从头到尾按主题、人物、情节三张表整理一遍；结果先作为每张表的新信息，由你决定是否放进表格。长剧本会分段读，每段一次模型请求。")
        } label: {
            HStack(spacing: 4) {
                if isRunning { ProgressView().controlSize(.mini) }
                Label("正文整理", systemImage: "text.badge.plus")
                    .labelStyle(.iconOnly)
                if pending > 0 { Text("\(pending)").monospacedDigit() }
                if failed { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .interfaceFont(.caption)
        .help("正文整理：按主题、人物、情节三张表，从写好的正文里整理出每一栏的内容，并说明哪一栏变了、依据正文哪里。已有的表会收到“新信息”，由你决定是否放进表格。自动整理只处理你改过的集（离开那一集，或停笔 3 分钟后）；每次整理是一次模型请求。")
        .accessibilityLabel("正文整理")
        .accessibilityValue(isRunning ? "正在整理" : statusText)
    }

    private var statusText: String {
        if let status = coordinator.statusByProject[projectID] { return status }
        let unreadable = coordinator.unreadableByProject[projectID] ?? 0
        if unreadable > 0 { return "有 \(unreadable) 份整理文件无法读取，已跳过；正文和资料不受影响。" }
        return coordinator.isAutomatic ? "会自动整理你改过的集" : "只在“现在整理本集”时整理"
    }
}

/// Something the 资料 does not have yet, as 正文整理 found it in one or more
/// episodes. Making it an entry starts that entry from the earliest finding.
struct StoryDigestClusterDetail: View {
    let cluster: StoryDigestCluster
    let create: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                Text(cluster.title).interfaceFont(.title3.weight(.semibold)).lineLimit(3).textSelection(.enabled)
                HStack(spacing: 8) {
                    Text("\(cluster.group.title) · 来自\(cluster.episodeLabels)的正文整理")
                    if cluster.isStale { Text("· 正文已改，待重新整理").foregroundStyle(.orange) }
                }
                .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            HStack(spacing: 8) {
                Button("新建为资料", systemImage: "plus.square.on.square", action: create)
                    .buttonStyle(.borderedProminent)
                    .help(cluster.entries.count > 1
                          ? "用最早的一条建成资料，其余几集的信息会作为这条资料的“新信息”，可以整合进去。"
                          : "在\(cluster.group.title)里新建这条资料。")
                Button("忽略", systemImage: "eye.slash", action: dismiss)
                Spacer(minLength: 0)
            }
            .controlSize(.small).buttonStyle(.bordered)
            .padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(cluster.entries) { entry in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.episodeLabel + (entry.isStale ? " · 正文已改" : ""))
                                .interfaceFont(.caption.weight(.medium))
                                .foregroundStyle(entry.isStale ? Color.orange : Color.secondary)
                            // 事实有正文原句作依据；推断没有，只是 AI 的归纳。
                            Text(entry.quote == nil ? "推断 · 没有正文原句" : "事实 · 有正文原句")
                                .interfaceFont(.caption2.weight(.medium))
                                .foregroundStyle(entry.quote == nil ? Color.orange : Color.secondary)
                            if entry.fields.isEmpty {
                                Text(verbatim: entry.text).interfaceFont(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if let quote = entry.quote {
                                    Text(verbatim: quote).interfaceFont(.system(size: 13)).textSelection(.enabled)
                                        .padding(10)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                                }
                            } else {
                                StoryDigestFieldList(fields: entry.fields)
                            }
                        }
                    }
                    Text("这是 AI 对正文的整理，不是你的设定。新建之前不会进入资料；新建后按栏目放进表格。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
                .padding(18)
            }
        }
        .accessibilityIdentifier("screenplay.planning-digest-detail")
    }
}

/// A place where the 正文 says something an entry contradicts.
struct StoryDigestConflictDetail: View {
    let entry: StoryDigestEntry
    let dismiss: () -> Void
    let showMaterial: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                Text(entry.title).interfaceFont(.title3.weight(.semibold)).lineLimit(3).textSelection(.enabled)
                HStack(spacing: 8) {
                    Label("与资料不一致 · \(entry.episodeLabel)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                    if entry.isStale { Text("· 正文已改，待重新整理").foregroundStyle(.orange) }
                }
                .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            HStack(spacing: 8) {
                if case .conflict(let conflict) = entry.kind {
                    Button("查看资料", systemImage: "doc.text") { showMaterial(conflict.materialID) }
                }
                Button("忽略", systemImage: "eye.slash", action: dismiss)
                Spacer(minLength: 0)
            }
            .controlSize(.small).buttonStyle(.bordered)
            .padding(.horizontal, 16).padding(.bottom, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(entry.quote == nil ? "推断 · 没有正文原句" : "事实 · 有正文原句")
                        .interfaceFont(.caption.weight(.medium))
                        .foregroundStyle(entry.quote == nil ? Color.orange : Color.secondary)
                    Text(verbatim: entry.text).interfaceFont(.system(size: 14)).lineSpacing(5).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let quote = entry.quote {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("正文原句").interfaceFont(.caption).foregroundStyle(.secondary)
                            Text(verbatim: quote).interfaceFont(.system(size: 13)).textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    Text("改正文、改资料，或者忽略，由你决定。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
                .padding(18)
            }
        }
        .accessibilityIdentifier("screenplay.planning-digest-detail")
    }
}

/// The columns a suggestion fills: each one's new content, what changed,
/// and the line of the text it rests on.
struct StoryDigestFieldList: View {
    let fields: [StoryDigestField]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(fields, id: \.label) { field in
                VStack(alignment: .leading, spacing: 3) {
                    Text(field.label).interfaceFont(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(verbatim: field.value).interfaceFont(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !field.reason.isEmpty {
                        Text(verbatim: field.reason).interfaceFont(.caption).foregroundStyle(.tint).textSelection(.enabled)
                    }
                    if let quote = field.quote {
                        Text(verbatim: "“\(quote)”").interfaceFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
    }
}

struct StoryDigestRow: View {
    let title: String
    let detail: String
    var isConflict = false
    var isStale = false

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: isConflict ? "exclamationmark.triangle.fill" : "sparkles")
                .foregroundStyle(isConflict ? Color.red : Color.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).lineLimit(1)
                Text(detail + (isStale ? " · 正文已改" : " · 正文整理"))
                    .interfaceFont(.caption).foregroundStyle(isStale ? Color.orange : Color.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
