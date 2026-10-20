import CryptoKit
import Foundation

nonisolated enum LockKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case characters, opening, outline, deathCause, creativeChoices
    var id: Self { self }
    var title: String {
        switch self {
        case .characters: "人设"
        case .opening: "开局"
        case .outline: "大纲"
        case .deathCause: "死因铁律"
        case .creativeChoices: "创作选择"
        }
    }
    var path: String {
        switch self {
        case .characters: "characters/_matrix.md"
        case .opening: "locks/opening.md"
        case .outline: "outline/_locked.md"
        case .deathCause: "locks/death-cause.md"
        case .creativeChoices: "locks/creative-choices.md"
        }
    }
    /// 作者仍可锁定的设定。死因铁律与创作选择不再提供入口。
    static let authorFacing: [LockKind] = [.characters, .opening, .outline]
    var draftPath: String { String(path.dropLast(3)) + ".draft.md" }
}

nonisolated struct LockedArtifact: Codable, Identifiable, Hashable, Sendable {
    var id: LockKind { kind }
    let kind: LockKind
    let version: Int
    let contentHash: String
    let locked: Bool
    let lockedAt: Date
}

nonisolated struct LockedBundle: Codable, Sendable {
    var schemaVersion = 1
    var artifacts: [LockedArtifact] = []
    var hasRequiredLocks: Bool {
        [LockKind.characters, .opening, .outline].allSatisfy { kind in
            artifacts.contains { $0.kind == kind && $0.locked }
        }
    }
}

nonisolated enum WorkbenchError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): value }
    }
}

/// Each project owns a local, exportable vault; SwiftData remains authoritative for episodes.
nonisolated struct LockedBundleStore: Sendable {
    let root: URL
    static func project(_ id: UUID) throws -> Self {
        let support = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        return Self(root: support.appendingPathComponent("\(ProductIdentity.applicationSupportFolder)/Projects/\(id.uuidString)", isDirectory: true))
    }
    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    func read(_ path: String) throws -> String {
        try String(contentsOf: url(path), encoding: .utf8)
    }
    func url(_ path: String) throws -> URL {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains(".."), !path.isEmpty else {
            throw WorkbenchError.message("项目文件路径无效。")
        }
        let target = root.appendingPathComponent(path)
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard target.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(resolvedRoot) else {
            throw WorkbenchError.message("项目路径越界。")
        }
        return target
    }
    func write(_ text: String, to path: String) throws {
        let target = try url(path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target, options: .atomic)
    }
    func load() throws -> LockedBundle {
        let manifest = try url("locks/manifest.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else { return LockedBundle() }
        let bundle = try JSONDecoder().decode(LockedBundle.self, from: Data(contentsOf: manifest))
        guard bundle.schemaVersion == 1,
              Set(bundle.artifacts.map(\.kind)).count == bundle.artifacts.count else {
            throw WorkbenchError.message("锁定包版本或条目无效。")
        }
        for artifact in bundle.artifacts {
            guard artifact.version > 0, artifact.locked,
                  Self.hash(try read(artifact.kind.path)) == artifact.contentHash else {
                throw WorkbenchError.message("\(artifact.kind.title)锁文件被修改或损坏，请复核并重新锁定。")
            }
        }
        return bundle
    }
    @discardableResult
    func lock(_ kind: LockKind, text: String) throws -> LockedArtifact {
        guard LockKind.authorFacing.contains(kind) else {
            throw WorkbenchError.message("\(kind.title)已从设定中移除。")
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("不能锁定空白\(kind.title)。")
        }
        var bundle = try load()
        let previous = bundle.artifacts.first { $0.kind == kind }
        let artifact = LockedArtifact(kind: kind, version: (previous?.version ?? 0) + 1,
            contentHash: Self.hash(text), locked: true, lockedAt: .now)
        // Keep immutable versions as recovery material if a multi-file write is interrupted.
        try write(text, to: "locks/versions/\(kind.rawValue)-v\(artifact.version).md")
        try write(text, to: kind.path)
        bundle.artifacts.removeAll { $0.kind == kind }
        bundle.artifacts.append(artifact)
        bundle.artifacts.sort { $0.kind.rawValue < $1.kind.rawValue }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(String(decoding: encoder.encode(bundle), as: UTF8.self), to: "locks/manifest.json")
        return artifact
    }
    func injection() throws -> (bundle: LockedBundle, text: String) {
        let bundle = try load()
        let text = try bundle.artifacts.filter { LockKind.authorFacing.contains($0.kind) }.map { artifact in
            "## 必须遵守：\(artifact.kind.title) v\(artifact.version) · SHA256 \(artifact.contentHash)\n\(try read(artifact.kind.path))"
        }.joined(separator: "\n\n")
        return (bundle, text)
    }
}
