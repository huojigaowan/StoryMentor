import Foundation

/// The episode that 正文整理 reads, captured at one moment.
nonisolated struct StoryDigestEpisode: Equatable, Sendable {
    let id: UUID
    let title: String
    let ordinal: Int
    let text: String
}

/// Saved 正文整理, one file per episode. It sits beside the 资料; it is never
/// the 资料 itself, and nothing here writes to the episode.
@MainActor
enum StoryDigestStore {
    static let directory = "story-digests"

    static func path(for episodeID: UUID) -> String { "\(directory)/\(episodeID.uuidString).json" }

    static func save(_ digest: StoryDigest, store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: try encoder.encode(digest), as: UTF8.self), to: path(for: digest.id))
    }

    /// Unreadable files are skipped and reported; one damaged file must not
    /// hide every other episode's 整理.
    static func all(store: LockedBundleStore) -> (digests: [StoryDigest], unreadable: Int) {
        guard let url = try? store.url(directory),
              let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else {
            return ([], 0)
        }
        let decoder = JSONDecoder()
        var digests: [StoryDigest] = []
        var unreadable = 0
        for file in files where file.pathExtension == "json" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let data = try? Data(contentsOf: file),
                  let digest = try? decoder.decode(StoryDigest.self, from: data),
                  digest.id == id, digest.schemaVersion == 1 else {
                unreadable += 1
                continue
            }
            digests.append(digest)
        }
        return (digests.sorted { $0.episodeOrdinal < $1.episodeOrdinal }, unreadable)
    }
}

@MainActor
enum StoryDigestService {
    static let maximumEpisodeUTF16 = 60_000
    static let materialsUTF16 = 24_000
    nonisolated static let chunkUTF16 = 40_000

    nonisolated struct Prepared: Sendable {
        let input: String
        /// Sent with their full text: only these can be named in a conflict.
        let materialsSent: [CreativeStoryMaterial]
        /// Every entry sent, in full or by title: an item may name any as its target.
        let knownIDs: Set<UUID>
        let omitted: [String]
    }

    /// `part` is (index, total) when the text is one segment of a longer whole.
    static func prepare(episode: StoryDigestEpisode, materials: [CreativeStoryMaterial],
                        part: (Int, Int)? = nil) throws -> Prepared {
        let text = episode.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw WorkbenchError.message("这一集还没有正文，暂时没有可整理的内容。") }
        guard episode.text.utf16.count <= maximumEpisodeUTF16 else {
            throw WorkbenchError.message("这一集超过 \(maximumEpisodeUTF16.formatted()) 字符，暂不整理；正文和资料都没有改动。")
        }
        var budget = materialsUTF16
        var sent: [CreativeStoryMaterial] = []
        var listed: [CreativeStoryMaterial] = []
        // The tables go first: they are what 整理 fills.
        let ordered = materials.filter { $0.group.pillar != nil } + materials.filter { $0.group.pillar == nil }
        for material in ordered {
            let size = material.title.utf16.count + material.text.utf16.count
            if material.isBinding, size <= budget { sent.append(material); budget -= size }
            else { listed.append(material) }
        }
        let omitted = listed.filter(\.isBinding).map { $0.title.isEmpty ? $0.kind : $0.title }
        let input = Input(
            episode: .init(title: episode.title, ordinal: episode.ordinal, text: episode.text,
                           part: part.map { .init(index: $0.0 + 1, total: $0.1) }),
            groups: StoryMaterialGroup.digestGroups.map { group in
                .init(key: group.rawValue, title: group.title, explanation: group.explanation,
                      columns: (group.pillar?.fields ?? []).map { .init(label: $0.label, prompt: $0.prompt) })
            },
            materials: sent.map { .init(id: $0.id, group: $0.group.title, kind: $0.kind, title: $0.title,
                                        episode: $0.episode, text: $0.text) },
            otherMaterials: listed.map { .init(id: $0.id, group: $0.group.title, kind: $0.kind, title: $0.title,
                                               episode: $0.episode, text: nil) },
            omittedMaterialTitles: omitted)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return Prepared(input: String(decoding: try encoder.encode(input), as: UTF8.self),
                        materialsSent: sent, knownIDs: Set((sent + listed).map(\.id)), omitted: omitted)
    }

    /// Reads the text segment by segment. Each segment is read against the
    /// tables as the segments before it left them, so a column grows over the
    /// whole text instead of being written again from each part. What comes
    /// back is, per table, the columns that differ from the 资料 as it is.
    static func run(episode: StoryDigestEpisode, materials: [CreativeStoryMaterial],
                    client: any StoryAICompleting, store: LockedBundleStore, requestID: UUID,
                    provider: String?, model: String?,
                    progress: ((Int, Int) -> Void)? = nil) async throws -> StoryDigest {
        if episode.text.utf16.count <= maximumEpisodeUTF16 {
            let prepared = try prepare(episode: episode, materials: materials)
            let digest = try await runSingle(episode: episode, prepared: prepared, client: client, store: store,
                                             requestID: requestID, provider: provider, model: model)
            var tables = StoryDigestTables(materials: materials)
            tables.apply(digest.items)
            return tables.digest(id: episode.id, title: episode.title, ordinal: episode.ordinal,
                                 sourceHash: digest.sourceHash, provider: provider, model: model,
                                 conflicts: digest.conflicts, dropped: digest.droppedConflicts)
        }
        let chunks = await Task.detached(priority: .utility) {
            ProjectWritingContextIndex.chunks(episode.text, limit: chunkUTF16)
        }.value
        var tables = StoryDigestTables(materials: materials)
        var conflicts: [StoryDigestConflict] = []
        var dropped = 0
        var seenConflicts = Set<String>()
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            progress?(index, chunks.count)
            let part = StoryDigestEpisode(id: episode.id, title: episode.title + " · 第\(index + 1)/\(chunks.count)段",
                                         ordinal: episode.ordinal, text: chunk.text)
            let prepared = try prepare(episode: part, materials: tables.materials, part: (index, chunks.count))
            let key = LockedBundleStore.hash(prepared.input + StoryAITask.storyDigest.instruction + (provider ?? "") + (model ?? ""))
            let path = "story-digest-chunks/\(episode.id.uuidString)/\(key).json"
            let cached = (try? store.read(path)).flatMap { try? JSONDecoder().decode(StoryDigest.self, from: Data($0.utf8)) }
            let digest: StoryDigest
            if let cached, cached.id == episode.id, cached.isCurrent(for: chunk.text) { digest = cached }
            else {
                do {
                    digest = try await runSingle(episode: part, prepared: prepared, client: client, store: store,
                                                 requestID: UUID(), provider: provider, model: model)
                } catch let error as WorkbenchError where !Task.isCancelled {
                    // A segment with nothing for the tables is not a failure of the whole.
                    if case .message(let text) = error, text.hasPrefix("这次整理没有得到可用内容") { continue }
                    throw error
                }
                try store.write(String(decoding: JSONEncoder().encode(digest), as: UTF8.self), to: path)
            }
            tables.apply(digest.items)
            for conflict in digest.conflicts where tables.isEntry(conflict.materialID) {
                let key = "\(conflict.materialID)\u{0}\(conflict.quote)\u{0}\(conflict.explanation)"
                if seenConflicts.insert(key).inserted { conflicts.append(conflict) }
            }
            dropped += digest.droppedConflicts
        }
        progress?(chunks.count, chunks.count)
        let digest = tables.digest(id: episode.id, title: episode.title, ordinal: episode.ordinal,
                                   sourceHash: LockedBundleStore.hash(episode.text), provider: provider, model: model,
                                   conflicts: conflicts, dropped: dropped)
        guard !digest.items.isEmpty || !digest.conflicts.isEmpty else {
            throw WorkbenchError.message("这次整理没有得到可用内容，没有保存；可以稍后再试。")
        }
        return digest
    }

    private static func runSingle(episode: StoryDigestEpisode, prepared: Prepared,
                                  client: any StoryAICompleting, store: LockedBundleStore, requestID: UUID,
                                  provider: String?, model: String?) async throws -> StoryDigest {
        try Task.checkCancellation()
        let completion = try await client.perform(task: .storyDigest, input: prepared.input, store: store,
            revising: nil, context: nil, requestID: requestID)
        try Task.checkCancellation()
        return try decode(completion.content, episode: episode, prepared: prepared,
                          provider: provider, model: model)
    }

    /// Keeps only what can be checked: a column must be one of its table's,
    /// a quote must appear word for word in the episode, a conflict must name
    /// an entry sent in full, and a target must be an entry that was sent at all.
    static func decode(_ content: String, episode: StoryDigestEpisode, prepared: Prepared,
                       provider: String?, model: String?) throws -> StoryDigest {
        let response: Response
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message("整理回复格式不完整，没有保存；正文和资料都没有改动。")
        }
        func verified(_ quote: String?) -> String? {
            guard let quote = quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty,
                  episode.text.range(of: quote, options: .literal) != nil else { return nil }
            return quote
        }
        func trimmed(_ text: String?) -> String { (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let items = response.items.compactMap { item -> StoryDigestItem? in
            let title = trimmed(item.title)
            guard let group = StoryMaterialGroup(rawValue: item.group)?.canonical,
                  StoryMaterialGroup.digestGroups.contains(group), let pillar = group.pillar, !title.isEmpty else { return nil }
            let claimed = Dictionary((item.fields ?? []).map { (trimmed($0.label), $0) }, uniquingKeysWith: { first, _ in first })
            let fields = pillar.fields.compactMap { column -> StoryDigestField? in
                guard let field = claimed[column.label] else { return nil }
                let value = trimmed(field.value)
                guard !value.isEmpty else { return nil }
                return StoryDigestField(label: column.label, value: value, reason: trimmed(field.reason),
                                        quote: verified(field.quote))
            }
            let text = fields.isEmpty ? trimmed(item.text) : fields.map { $0.label + "：" + $0.value }.joined(separator: "\n")
            guard !text.isEmpty else { return nil }
            let target = item.materialID.flatMap(UUID.init(uuidString:)).flatMap { prepared.knownIDs.contains($0) ? $0 : nil }
            return StoryDigestItem(group: group, title: title, text: text,
                                   quote: verified(item.quote) ?? fields.lazy.compactMap(\.quote).first,
                                   targetID: target, fields: fields)
        }
        let sent = Dictionary(uniqueKeysWithValues: prepared.materialsSent.map { ($0.id, $0) })
        var conflicts: [StoryDigestConflict] = []
        var dropped = 0
        for claim in response.conflicts {
            let explanation = claim.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = UUID(uuidString: claim.materialID), let material = sent[id],
                  let quote = verified(claim.quote), !explanation.isEmpty else {
                dropped += 1
                continue
            }
            conflicts.append(StoryDigestConflict(materialID: id, materialTitle: material.title,
                                                 quote: quote, explanation: explanation))
        }
        guard !items.isEmpty || !conflicts.isEmpty else {
            throw WorkbenchError.message("这次整理没有得到可用内容，没有保存；可以稍后再试。")
        }
        return StoryDigest(id: episode.id, episodeTitle: episode.title, episodeOrdinal: episode.ordinal,
                           sourceHash: LockedBundleStore.hash(episode.text), provider: provider, model: model,
                           items: items, conflicts: conflicts, droppedConflicts: dropped)
    }

    private nonisolated struct Input: Encodable {
        struct Part: Encodable { let index: Int; let total: Int }
        struct Episode: Encodable { let title: String; let ordinal: Int; let text: String; let part: Part? }
        struct Column: Encodable { let label: String; let prompt: String }
        struct Group: Encodable { let key: String; let title: String; let explanation: String; let columns: [Column] }
        struct Material: Encodable {
            let id: UUID; let group: String; let kind: String; let title: String; let episode: Int?; let text: String?
        }
        let episode: Episode
        let groups: [Group]
        let materials: [Material]
        let otherMaterials: [Material]
        let omittedMaterialTitles: [String]
    }

    private nonisolated struct Response: Decodable {
        struct Field: Decodable {
            let label: String
            let value: String?
            let reason: String?
            let quote: String?
        }
        struct Item: Decodable {
            let group: String
            let title: String?
            let text: String?
            let quote: String?
            let materialID: String?
            let fields: [Field]?
        }
        struct Conflict: Decodable {
            let materialID: String
            let quote: String?
            let explanation: String
        }
        let items: [Item]
        let conflicts: [Conflict]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            items = try container.decodeIfPresent([Item].self, forKey: .items) ?? []
            conflicts = try container.decodeIfPresent([Conflict].self, forKey: .conflicts) ?? []
        }

        private enum CodingKeys: String, CodingKey { case items, conflicts }
    }
}

/// The 主题、人物 and 情节 tables while 整理 reads: the 资料's own tables,
/// plus the people the text has that the 资料 does not, each table growing
/// column by column as items come in.
nonisolated struct StoryDigestTables {
    private struct Table {
        let id: UUID
        /// Not in the 资料: the ID only lets later segments name it.
        let isNew: Bool
        let group: StoryMaterialGroup
        let pillar: StoryPillar
        let kind: String
        var title: String
        let original: StoryForm
        var form: StoryForm
        var reasons: [String: StoryDigestField] = [:]
        var quote: String?
    }

    private var tables: [Table] = []
    private let others: [CreativeStoryMaterial]
    /// Items with no columns: kept as they came.
    private var loose: [StoryDigestItem] = []

    init(materials: [CreativeStoryMaterial]) {
        var others: [CreativeStoryMaterial] = []
        for material in materials {
            guard let pillar = material.group.pillar else { others.append(material); continue }
            let form = StoryForm.parse(material.text, as: pillar)
            tables.append(Table(id: material.id, isNew: false, group: material.group, pillar: pillar,
                                kind: material.kind, title: material.title, original: form, form: form))
        }
        self.others = others
    }

    /// The 资料 as the next segment is to read it: the tables as filled so far.
    var materials: [CreativeStoryMaterial] {
        tables.map { table in
            CreativeStoryMaterial(id: table.id, group: table.group, kind: table.kind, title: table.title,
                                  status: .current, text: table.form.render(as: table.pillar))
        } + others
    }

    /// A real 资料 entry, not one of the stand-ins for a new table.
    func isEntry(_ id: UUID) -> Bool {
        !tables.contains { $0.id == id && $0.isNew }
    }

    mutating func apply(_ items: [StoryDigestItem]) {
        for item in items {
            guard let pillar = item.group.pillar, !item.columns.isEmpty else { loose.append(item); continue }
            let name = StoryDigestPresentation.normalized(item.title)
            var index = item.targetID.flatMap { id in tables.firstIndex { $0.id == id && $0.pillar == pillar } }
            if index == nil, pillar.isSingle { index = tables.firstIndex { $0.pillar == pillar } }
            if index == nil, !StoryDigestPresentation.ambiguousTitles.contains(name) {
                let named = tables.indices.filter { tables[$0].pillar == pillar && StoryDigestPresentation.normalized(tables[$0].title) == name }
                if named.count == 1 { index = named[0] }
            }
            if index == nil {
                tables.append(Table(id: UUID(), isNew: true, group: item.group, pillar: pillar, kind: pillar.area.title,
                                    title: pillar.isSingle ? pillar.title : item.title, original: StoryForm(), form: StoryForm()))
                index = tables.count - 1
            }
            guard let index else { continue }
            for field in item.columns {
                tables[index].form[field.label] = field.value
                tables[index].reasons[field.label] = field
            }
            if tables[index].quote == nil { tables[index].quote = item.quote }
        }
    }

    /// One item per table that ends up different from the 资料: only the
    /// columns that changed, each with its whole new content.
    func digest(id: UUID, title: String, ordinal: Int, sourceHash: String, provider: String?, model: String?,
                conflicts: [StoryDigestConflict], dropped: Int) -> StoryDigest {
        var items: [StoryDigestItem] = []
        for table in tables {
            let fields = table.pillar.fields.compactMap { column -> StoryDigestField? in
                let value = table.form[column.label]
                guard value != table.original[column.label], !value.isEmpty, let found = table.reasons[column.label] else { return nil }
                return StoryDigestField(label: column.label, value: value, reason: found.reason, quote: found.quote)
            }
            guard !fields.isEmpty else { continue }
            items.append(StoryDigestItem(group: table.group, title: table.title,
                                         text: fields.map { $0.label + "：" + $0.value }.joined(separator: "\n"),
                                         quote: table.quote, targetID: table.isNew ? nil : table.id, fields: fields))
        }
        return StoryDigest(id: id, episodeTitle: title, episodeOrdinal: ordinal, sourceHash: sourceHash,
                           provider: provider, model: model, items: items + loose, conflicts: conflicts,
                           droppedConflicts: dropped)
    }
}
