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

    nonisolated struct Prepared: Sendable {
        let input: String
        /// Sent with their full text: only these can be named in a conflict.
        let materialsSent: [CreativeStoryMaterial]
        /// Every entry sent, in full or by title: an item may name any as its target.
        let knownIDs: Set<UUID>
        let omitted: [String]
    }

    static func prepare(episode: StoryDigestEpisode, materials: [CreativeStoryMaterial]) throws -> Prepared {
        let text = episode.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw WorkbenchError.message("这一集还没有正文，暂时没有可整理的内容。") }
        guard episode.text.utf16.count <= maximumEpisodeUTF16 else {
            throw WorkbenchError.message("这一集超过 \(maximumEpisodeUTF16.formatted()) 字符，暂不整理；正文和资料都没有改动。")
        }
        var budget = materialsUTF16
        var sent: [CreativeStoryMaterial] = []
        var listed: [CreativeStoryMaterial] = []
        for material in materials {
            let size = material.title.utf16.count + material.text.utf16.count
            if material.isBinding, size <= budget { sent.append(material); budget -= size }
            else { listed.append(material) }
        }
        let omitted = listed.filter(\.isBinding).map { $0.title.isEmpty ? $0.kind : $0.title }
        let input = Input(
            episode: .init(title: episode.title, ordinal: episode.ordinal, text: episode.text),
            // What kind of work this is is the author's call; 整理 never files anything under 故事类型.
            groups: StoryMaterialGroup.allCases.filter { $0 != .genre }
                .map { .init(key: $0.rawValue, title: $0.title, explanation: $0.explanation) },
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

    static func run(episode: StoryDigestEpisode, materials: [CreativeStoryMaterial],
                    client: any StoryAICompleting, store: LockedBundleStore, requestID: UUID,
                    provider: String?, model: String?) async throws -> StoryDigest {
        let prepared = try prepare(episode: episode, materials: materials)
        try Task.checkCancellation()
        let completion = try await client.perform(task: .storyDigest, input: prepared.input, store: store,
            revising: nil, context: nil, requestID: requestID)
        try Task.checkCancellation()
        return try decode(completion.content, episode: episode, prepared: prepared,
                          provider: provider, model: model)
    }

    /// Keeps only what can be checked: a quote must appear word for word in
    /// the episode, a conflict must name an entry sent in full, and a target
    /// must be an entry that was sent at all.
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
        let items = response.items.compactMap { item -> StoryDigestItem? in
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let group = StoryMaterialGroup(rawValue: item.group), group != .genre,
                  !title.isEmpty, !text.isEmpty else { return nil }
            let target = item.materialID.flatMap(UUID.init(uuidString:)).flatMap { prepared.knownIDs.contains($0) ? $0 : nil }
            return StoryDigestItem(group: group, title: title, text: text, quote: verified(item.quote), targetID: target)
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
        struct Episode: Encodable { let title: String; let ordinal: Int; let text: String }
        struct Group: Encodable { let key: String; let title: String; let explanation: String }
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
        struct Item: Decodable {
            let group: String
            let title: String
            let text: String
            let quote: String?
            let materialID: String?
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
