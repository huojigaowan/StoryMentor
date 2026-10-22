import CryptoKit
import Foundation
import SwiftData
import Observation

/// One identity vocabulary for notes, manuscripts, screenplay scenes and research.
/// Storage remains in its original database/vault; these values never own mutable models.
nonisolated enum UnifiedDocumentKind: String, Codable, CaseIterable, Sendable {
    case librarySheet, screenplayEpisode, screenplayScene, material
}

@MainActor @Observable
final class UnifiedDocumentNavigation {
    static let shared = UnifiedDocumentNavigation()
    private(set) var pending: UnifiedDocumentReference?
    func request(_ reference: UnifiedDocumentReference) { pending = reference }
    func finish(_ reference: UnifiedDocumentReference) {
        if pending == reference { pending = nil }
    }
}

nonisolated struct UnifiedDocumentReference: Codable, Hashable, Sendable, Identifiable {
    let kind: UnifiedDocumentKind
    let documentID: UUID
    var projectID: UUID? = nil
    var anchor: String? = nil

    var id: String { kind.rawValue + ":" + documentID.uuidString.lowercased() + (anchor.map { "#" + $0 } ?? "") }

    var stableURL: String {
        var parts = URLComponents()
        parts.scheme = "storymentor"
        parts.host = switch kind {
        case .librarySheet: "sheet"
        case .screenplayEpisode, .screenplayScene: "episode"
        case .material: "material"
        }
        parts.path = "/" + documentID.uuidString.lowercased()
        if let projectID { parts.queryItems = [URLQueryItem(name: "project", value: projectID.uuidString.lowercased())] }
        parts.fragment = anchor
        return parts.string ?? ""
    }

    init(kind: UnifiedDocumentKind, documentID: UUID, projectID: UUID? = nil, anchor: String? = nil) {
        self.kind = kind; self.documentID = documentID; self.projectID = projectID; self.anchor = anchor
    }

    init?(url: String) {
        guard let parts = URLComponents(string: url), parts.scheme?.lowercased() == "storymentor",
              let id = UUID(uuidString: String(parts.path.dropFirst())) else { return nil }
        let kind: UnifiedDocumentKind
        switch parts.host?.lowercased() {
        case "sheet": kind = .librarySheet
        case "episode": kind = parts.fragment == nil ? .screenplayEpisode : .screenplayScene
        case "material": kind = .material
        default: return nil
        }
        self.init(kind: kind, documentID: id,
                  projectID: parts.queryItems?.first(where: { $0.name == "project" })?.value.flatMap(UUID.init(uuidString:)),
                  anchor: parts.fragment)
    }
}

nonisolated struct UnifiedDocumentSnapshot: Codable, Equatable, Sendable, Identifiable {
    let reference: UnifiedDocumentReference
    let title: String
    let text: String
    let sourceHash: String
    let ordinal: Int
    let updatedAt: Date
    let isMaterial: Bool
    let path: [String]
    /// Author-selected review scope; references keep their actual navigation owner.
    var scopeProjectID: UUID? = nil

    var id: String { reference.id }
    var kind: UnifiedDocumentKind { reference.kind }
    var projectID: UUID? { scopeProjectID ?? reference.projectID }

    init(reference: UnifiedDocumentReference, title: String, text: String, ordinal: Int = 0,
         updatedAt: Date = .now, isMaterial: Bool = false, path: [String] = [], scopeProjectID: UUID? = nil) {
        self.reference = reference; self.title = title; self.text = text
        self.sourceHash = LockedBundleStore.hash(text)
        self.ordinal = ordinal; self.updatedAt = updatedAt; self.isMaterial = isMaterial; self.path = path
        self.scopeProjectID = scopeProjectID
    }
}

@MainActor
enum UnifiedDocumentCatalog {
    static func librarySnapshots(sheets: [LibrarySheet], liveTexts: [UUID: String] = [:],
                                 scopeProjectID: UUID? = nil) -> [UnifiedDocumentSnapshot] {
        sheets.filter { !LibraryStore.isInTrash($0) }.map { sheet in
            let text = liveTexts[sheet.id] ?? sheet.text
            return UnifiedDocumentSnapshot(
                reference: UnifiedDocumentReference(kind: .librarySheet, documentID: sheet.id,
                                                    projectID: sheet.group?.root.id ?? sheet.id),
                title: MarkdownXL.title(of: text), text: text, ordinal: sheet.ordinal, updatedAt: sheet.updatedAt,
                isMaterial: sheet.countsAsMaterial, path: groupPath(sheet.group), scopeProjectID: scopeProjectID)
        }
    }

    static func snapshot(context: ModelContext, projectID: UUID) throws -> [UnifiedDocumentSnapshot] {
        try capture(in: context, projectID: projectID)
    }

    /// Explicit editor handoff, separate from the pure snapshot API used by
    /// previews/tests. A conflicting open draft must fail before AI reads it.
    static func flushEditors(for projectID: UUID? = nil, in context: ModelContext) throws {
        let (libraryRoots, screenplayIDs) = try relatedProjects(projectID, in: context)
        if projectID == nil {
            try LibraryEditorSync.publishOpenEditors()
        } else {
            let sheets = try context.fetch(FetchDescriptor<LibrarySheet>()).filter {
                libraryRoots.contains($0.group?.root.id ?? $0.id) && !LibraryStore.isInTrash($0)
            }
            try LibraryEditorSync.publishOpenEditors(sheetIDs: Set(sheets.map(\.id)))
        }
        for project in try context.fetch(FetchDescriptor<StoryProject>())
            where projectID == nil || screenplayIDs.contains(project.id) {
            ScreenplayEditorSync.flush(projectID: project.id)
        }
    }

    /// Pass editor-owned text in `liveTexts` before a request. A failed material read throws:
    /// callers must not silently present incomplete research as a complete project.
    static func capture(in context: ModelContext, projectID: UUID? = nil, liveTexts: [UUID: String] = [:],
                        includeScreenplayMaterials: Bool = true,
                        includeSceneSnapshots: Bool = true) throws -> [UnifiedDocumentSnapshot] {
        let (libraryRoots, screenplayIDs) = try relatedProjects(projectID, in: context)
        let sheets = try context.fetch(FetchDescriptor<LibrarySheet>()).filter {
            projectID == nil || libraryRoots.contains($0.group?.root.id ?? $0.id)
        }
        var documents = librarySnapshots(sheets: sheets, liveTexts: liveTexts, scopeProjectID: projectID)
        let projects = try context.fetch(FetchDescriptor<StoryProject>()).filter { projectID == nil || screenplayIDs.contains($0.id) }
        for project in projects {
            documents += try screenplaySnapshots(project, in: context, scopeProjectID: projectID,
                liveTexts: liveTexts, includeMaterials: includeScreenplayMaterials, includeScenes: includeSceneSnapshots)
        }
        return documents
    }

    private static func relatedProjects(_ projectID: UUID?, in context: ModelContext) throws -> (Set<UUID>, Set<UUID>) {
        let groups = try context.fetch(FetchDescriptor<LibraryGroup>())
        var libraryRoots = Set(projectID.map { [$0] } ?? [])
        var screenplayIDs = Set(projectID.map { [$0] } ?? [])
        if let projectID {
            if let root = groups.first(where: { $0.id == projectID && $0.parent == nil }),
               root.kind == .project || root.kind == .screenplay, let associated = root.screenplayProjectID {
                screenplayIDs.insert(associated)
            }
            for group in groups where group.parent == nil && group.kind == .project
                && group.screenplayProjectID == projectID && !LibraryStore.isInTrash(group) {
                libraryRoots.insert(group.id)
            }
        }
        return (libraryRoots, screenplayIDs)
    }

    private static func screenplaySnapshots(_ project: StoryProject, in context: ModelContext, scopeProjectID projectID: UUID?,
                                            liveTexts: [UUID: String], includeMaterials: Bool,
                                            includeScenes: Bool) throws -> [UnifiedDocumentSnapshot] {
        var documents: [UnifiedDocumentSnapshot] = []
            let episodes = project.episodes.sorted { $0.ordinal < $1.ordinal }
            if episodes.isEmpty {
                documents.append(UnifiedDocumentSnapshot(
                    reference: UnifiedDocumentReference(kind: .screenplayEpisode, documentID: project.id, projectID: project.id),
                    title: project.title, text: liveTexts[project.id] ?? project.screenplayText,
                    updatedAt: project.updatedAt, path: [project.title], scopeProjectID: projectID))
            }
            for episode in episodes {
                let text = liveTexts[episode.id] ?? episode.bodyText
                documents.append(UnifiedDocumentSnapshot(
                    reference: UnifiedDocumentReference(kind: .screenplayEpisode, documentID: episode.id, projectID: project.id),
                    title: episode.title, text: text, ordinal: episode.ordinal, updatedAt: episode.updatedAt,
                    path: [project.title], scopeProjectID: projectID))
                guard includeScenes else { continue }
                let state = try ProjectPersistenceStore.existingScreenplayState(documentID: episode.id, in: context)
                let paragraphs = ScreenplayElementResolver.paragraphs(in: text,
                    assignments: state?.documentElementAssignments ?? [], styles: state?.elementStyles ?? [])
                var occurrences: [String: Int] = [:]
                for scene in ScreenplayScenes.split(paragraphs) {
                    guard let first = scene.paragraphs.first, let last = scene.paragraphs.last else { continue }
                    let range = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
                    let body = (text as NSString).substring(with: range)
                    let heading = scene.heading
                    occurrences[heading, default: 0] += 1
                    // Existing scene records provide durable anchors; unrecorded scenes use a
                    // heading plus occurrence anchor until the screenplay assigns a scene ID.
                    let record = state?.sceneRecords.first { $0.order == scene.number - 1 && $0.heading == heading }
                    let anchor = record.map { "scene-" + $0.id.uuidString.lowercased() }
                        ?? "heading-" + String(LockedBundleStore.hash(heading).prefix(16)) + "-\(occurrences[heading]!)"
                    documents.append(UnifiedDocumentSnapshot(
                        reference: UnifiedDocumentReference(kind: .screenplayScene, documentID: episode.id,
                                                            projectID: project.id, anchor: anchor),
                        title: heading, text: body, ordinal: scene.number, updatedAt: episode.updatedAt,
                        path: [project.title, episode.title], scopeProjectID: projectID))
                }
            }
            if includeMaterials {
                let materials = try StoryMaterialCatalog.current(store: LockedBundleStore.project(project.id))
                for (index, material) in materials.enumerated() {
                    documents.append(UnifiedDocumentSnapshot(
                        reference: UnifiedDocumentReference(kind: .material, documentID: material.id, projectID: project.id),
                        title: material.title, text: material.text, ordinal: index,
                        updatedAt: project.updatedAt, isMaterial: true, path: [project.title, material.group.title], scopeProjectID: projectID))
                }
            }
        return documents
    }

    static func groupPath(_ group: LibraryGroup?) -> [String] {
        var path: [String] = []
        var node = group
        while let current = node { path.insert(current.title, at: 0); node = current.parent }
        return path
    }
}
