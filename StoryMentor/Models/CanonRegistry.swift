import CryptoKit
import Foundation

nonisolated struct CanonCharacter: Codable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let aliases: [String]
    let profile: String
}
nonisolated struct CanonRule: Codable, Identifiable, Sendable {
    let id: UUID
    let source: String
    let text: String
}
nonisolated struct CanonRegistry: Codable, Sendable {
    var schemaVersion = 1
    let characters: [CanonCharacter]
    let rules: [CanonRule]
    var prompt: String {
        "角色身份ID（姓名不是替代ID）：\n" + characters.map { "\($0.id.uuidString)：\($0.name)；别名：\($0.aliases.joined(separator: "、"))" }.joined(separator: "\n")
        + "\n约束ID：\n" + rules.map { "\($0.id.uuidString)：\($0.text)" }.joined(separator: "\n")
    }
}

nonisolated enum CanonRegistryStore {
    static func identity(namespace: String, value: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data((namespace + ":" + value).utf8)))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5],
            (bytes[6] & 0x0f) | 0x50, bytes[7], (bytes[8] & 0x3f) | 0x80, bytes[9],
            bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
    static func build(_ store: LockedBundleStore) throws -> CanonRegistry {
        let bundle = try store.load()
        var characters: [CanonCharacter] = [], rules: [CanonRule] = []
        let namespace = store.root.lastPathComponent
        if bundle.artifacts.contains(where: { $0.kind == .characters }) {
            let opening = (try? store.read(LockKind.opening.path)) ?? ""
            characters = try self.characters(matrix: store.read(LockKind.characters.path), opening: opening, namespace: namespace)
        }
        for character in characters {
            rules.append(.init(id: identity(namespace: namespace, value: "profile:" + character.name), source: "人设", text: "遵守角色" + character.name + "的已锁人设。"))
        }
        for artifact in bundle.artifacts where artifact.kind != .characters && LockKind.authorFacing.contains(artifact.kind) {
            let text = try store.read(artifact.kind.path)
            rules.append(.init(id: identity(namespace: namespace, value: "lock:" + artifact.kind.rawValue),
                source: artifact.kind.title, text: "遵守已锁\(artifact.kind.title) v\(artifact.version)；SHA256 \(artifact.contentHash)。"))
            if artifact.kind != .outline {
                for line in text.components(separatedBy: .newlines) where line.hasPrefix("- ") {
                    rules.append(.init(id: identity(namespace: namespace, value: artifact.kind.rawValue + ":" + line), source: artifact.kind.title, text: String(line.dropFirst(2))))
                }
            }
        }
        return CanonRegistry(characters: characters, rules: rules)
    }

    /// One locked identity per person. A transmigrator and the original body share that identity.
    static func characters(matrix: String, opening: String, namespace: String) throws -> [CanonCharacter] {
        var people = sectionPeople(in: matrix)
        if people.isEmpty { people = tablePeople(in: matrix) }
        let primaries = people.map(\.name)
        guard Set(primaries).count == primaries.count else { throw WorkbenchError.message("人设存在重名条目，请合并后重新锁定。") }
        linkTransmigrators(&people, opening: opening)
        let merged = mergeSamePerson(people)
        return merged.map {
            CanonCharacter(id: identity(namespace: namespace, value: "character:" + $0.name), name: $0.name, aliases: $0.aliases, profile: $0.profile)
        }
    }

    fileprivate struct DraftPerson {
        var name: String
        var aliases: [String]
        var profile: String
    }

    private static func sectionPeople(in matrix: String) -> [DraftPerson] {
        var people: [DraftPerson] = []
        let matrix = matrix.hasPrefix("## ") ? "\n" + matrix : matrix
        for section in matrix.components(separatedBy: "\n## ").dropFirst() {
            let raw = section.components(separatedBy: .newlines).first ?? ""
            guard let heading = headingIdentity(raw) else { continue }
            var aliases = heading.aliases
            for line in section.components(separatedBy: .newlines) where line.hasPrefix("同一人") {
                let value = line.replacingOccurrences(of: #"^同一人\s*[:：]?\s*"#, with: "", options: .regularExpression)
                aliases.append(contentsOf: personTokens(in: value))
            }
            people.append(DraftPerson(name: heading.name, aliases: uniqueNames(aliases, except: heading.name), profile: section))
        }
        return people
    }

    private static func tablePeople(in matrix: String) -> [DraftPerson] {
        var people: [DraftPerson] = []
        for line in matrix.components(separatedBy: .newlines) where line.hasPrefix("|") {
            let fields = line.split(separator: "|", omittingEmptySubsequences: false)
            guard fields.count > 2 else { continue }
            let name = fields[1].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "")
            guard isPersonName(name), !people.contains(where: { $0.name == name }) else { continue }
            people.append(DraftPerson(name: name, aliases: [], profile: line))
        }
        return people
    }

    private static func headingIdentity(_ raw: String) -> (name: String, aliases: [String])? {
        var line = raw.replacingOccurrences(of: #"^(?:[一二三四五六七八九十百]+[、.．]|[0-9]+[、.．])\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        var aliases: [String] = []
        if let regex = try? NSRegularExpression(pattern: #"[（(]([^）)]+)[）)]"#) {
            let ns = line as NSString
            for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                aliases.append(contentsOf: personTokens(in: ns.substring(with: match.range(at: 1))))
            }
            line = regex.stringByReplacingMatches(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length), withTemplate: "")
        }
        let names = line.components(separatedBy: CharacterSet(charactersIn: "/／、")).flatMap { personTokens(in: $0) }
        guard let name = names.first, !name.contains("附"), !name.contains("汇总"), !name.contains("待确认") else { return nil }
        return (name, uniqueNames(Array(names.dropFirst()) + aliases, except: name))
    }

    /// Mind name immediately before 穿入, and the locked character it enters when that name follows.
    private static func linkTransmigrators(_ people: inout [DraftPerson], opening: String) {
        let known = people.map(\.name)
        let corpus = opening + "\n" + people.map(\.profile).joined(separator: "\n")
        guard let regex = try? NSRegularExpression(pattern: #"(\p{Han}+)穿入(\p{Han}*)"#) else { return }
        let ns = corpus as NSString
        for match in regex.matches(in: corpus, range: NSRange(location: 0, length: ns.length)) {
            let mind = mindToken(ns.substring(with: match.range(at: 1)))
            guard isPersonName(mind) else { continue }
            let right = ns.substring(with: match.range(at: 2))
            let crossers = people.indices.filter { people[$0].profile.contains("穿越") }
            if let body = known.filter({ right.hasPrefix($0) }).max(by: { $0.count < $1.count }),
               let index = people.firstIndex(where: { $0.name == body }) {
                people[index].aliases.append(mind)
            } else if crossers.count == 1, let index = crossers.first {
                people[index].aliases.append(mind)
            }
            if let mindIndex = people.firstIndex(where: { $0.name == mind }),
               let body = known.filter({ right.hasPrefix($0) }).max(by: { $0.count < $1.count }) {
                people[mindIndex].aliases.append(body)
            }
        }
        for index in people.indices {
            people[index].aliases = uniqueNames(people[index].aliases, except: people[index].name)
        }
    }

    private static func mindToken(_ run: String) -> String {
        run.count <= 4 ? run : String(run.suffix(3))
    }

    private static func mergeSamePerson(_ people: [DraftPerson]) -> [DraftPerson] {
        var used = Set<Int>()
        var merged: [DraftPerson] = []
        for index in people.indices where used.insert(index).inserted {
            var person = people[index]
            var grew = true
            while grew {
                grew = false
                for other in people.indices where !used.contains(other) && sharesIdentity(person, people[other]) {
                    used.insert(other)
                    person.aliases.append(people[other].name)
                    person.aliases.append(contentsOf: people[other].aliases)
                    person.profile += "\n\n" + people[other].profile
                    grew = true
                }
            }
            person.aliases = uniqueNames(person.aliases, except: person.name)
            merged.append(person)
        }
        return merged
    }

    private static func sharesIdentity(_ lhs: DraftPerson, _ rhs: DraftPerson) -> Bool {
        let left = Set([lhs.name] + lhs.aliases), right = Set([rhs.name] + rhs.aliases)
        return !left.isDisjoint(with: right)
    }

    private static func personTokens(in text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: "、，, \t")).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter(isPersonName)
    }

    private static func isPersonName(_ name: String) -> Bool {
        guard (2...20).contains(name.count), name.range(of: #"^\p{Han}+$"#, options: .regularExpression) != nil else { return false }
        let blocked = ["提及", "人物", "待确认", "汇总", "草稿", "项目", "内容", "姓名", "角色", "证据", "推断", "尸体"]
        return !blocked.contains(where: name.contains)
    }

    private static func uniqueNames(_ names: [String], except: String) -> [String] {
        var seen = Set<String>()
        return names.filter { $0 != except && isPersonName($0) && seen.insert($0).inserted }
    }

    static func persist(_ store: LockedBundleStore) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(build(store)), as: UTF8.self), to: "locks/canon-registry.json")
    }
}

nonisolated enum ProjectOrigin: String, Codable, CaseIterable, Identifiable, Sendable {
    case original, adaptation
    var id: String { rawValue }
    var title: String { self == .original ? "原创" : "改编" }
}

/// Planning spec stored beside the outline. Missing keys keep the previous file's ending and episode count.
nonisolated struct SeriesPlanSpec: Codable, Sendable, Equatable {
    var origin: ProjectOrigin
    var episodeCount: Int
    var ending: String
    var targetDurationSeconds: Int
    var targetBodyCharacters: Int
    /// Empty means no cap. The number is US dollars, the same unit as the editable reference price table.
    var budgetUSDText: String

    /// Projects that have never saved a spec keep the previous implicit 40-episode plan.
    static let defaultValue = SeriesPlanSpec(episodeCount: 40, ending: "")
    /// Written only when the author creates a project. Existing plan files are not rewritten.
    static let newProject = SeriesPlanSpec(episodeCount: 100, ending: "", targetDurationSeconds: 90, targetBodyCharacters: 800)

    init(
        origin: ProjectOrigin = .original,
        episodeCount: Int,
        ending: String,
        targetDurationSeconds: Int = 90,
        targetBodyCharacters: Int = 800,
        budgetUSDText: String = ""
    ) {
        self.origin = origin
        self.episodeCount = episodeCount
        self.ending = ending
        self.targetDurationSeconds = targetDurationSeconds
        self.targetBodyCharacters = targetBodyCharacters
        self.budgetUSDText = budgetUSDText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private enum CodingKeys: String, CodingKey {
        case origin, episodeCount, ending, targetDurationSeconds, targetBodyCharacters, budgetUSDText
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        origin = try container.decodeIfPresent(ProjectOrigin.self, forKey: .origin) ?? .original
        episodeCount = try container.decode(Int.self, forKey: .episodeCount)
        ending = try container.decodeIfPresent(String.self, forKey: .ending) ?? ""
        targetDurationSeconds = try container.decodeIfPresent(Int.self, forKey: .targetDurationSeconds) ?? 90
        targetBodyCharacters = try container.decodeIfPresent(Int.self, forKey: .targetBodyCharacters) ?? 800
        budgetUSDText = try container.decodeIfPresent(String.self, forKey: .budgetUSDText) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(origin, forKey: .origin)
        try container.encode(episodeCount, forKey: .episodeCount)
        try container.encode(ending, forKey: .ending)
        try container.encode(targetDurationSeconds, forKey: .targetDurationSeconds)
        try container.encode(targetBodyCharacters, forKey: .targetBodyCharacters)
        try container.encode(budgetUSDText, forKey: .budgetUSDText)
    }
}

nonisolated enum SeriesPlanPolicy {
    static func spec(_ store: LockedBundleStore) throws -> SeriesPlanSpec {
        let url = try store.url("outline/plan-spec.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return .defaultValue }
        let result = try JSONDecoder().decode(SeriesPlanSpec.self, from: Data(contentsOf: url))
        guard (1...120).contains(result.episodeCount) else { throw WorkbenchError.message("整剧集数必须为1至120。") }
        return result
    }
    static func save(_ spec: SeriesPlanSpec, store: LockedBundleStore) throws {
        guard (1...120).contains(spec.episodeCount) else { throw WorkbenchError.message("集数无效。") }
        guard (30...600).contains(spec.targetDurationSeconds) else { throw WorkbenchError.message("单集时长要在 30 到 600 秒之间。") }
        guard (100...8000).contains(spec.targetBodyCharacters) else { throw WorkbenchError.message("单集字数要在 100 到 8000 之间。") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(spec), as: UTF8.self), to: "outline/plan-spec.json")
    }
}
