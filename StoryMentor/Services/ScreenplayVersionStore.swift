import CryptoKit
import Foundation
import SwiftData

struct ScreenplayVersionManifest: Codable, Identifiable, Hashable {
    var id: UUID
    var projectID: UUID
    var title: String
    var parentID: UUID?
    var createdAt: Date
    var source: String
    var contentHash: String
    var snapshotFile: String
}
struct ScreenplayVersionMetadata: Codable { var assignments: [ScreenplayParagraphElementAssignment]; var styles: [ScreenplayElementStyleDefinition]; var document: Data; var production: Data; var outline: String; var templateID: String?; var generationTemplateData: Data?; var sceneRecords: Data? }

enum ScreenplayVersionStore {
    static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    static func metadataData(assignments: [ScreenplayParagraphElementAssignment], styles: [ScreenplayElementStyleDefinition], document: Data, production: Data, outline: String, templateID: String?, generationTemplateData: Data? = nil, sceneRecords: Data? = nil) throws -> Data { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return try encoder.encode(ScreenplayVersionMetadata(assignments: assignments, styles: styles, document: document, production: production, outline: outline, templateID: templateID, generationTemplateData: generationTemplateData, sceneRecords: sceneRecords)) }
    static func root(for projectID: UUID) throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let current = support.appendingPathComponent(
            "\(ProductIdentity.applicationSupportFolder)/Versions/\(projectID.uuidString)",
            isDirectory: true
        )
        let legacy = support.appendingPathComponent(
            "\(ProductIdentity.legacyApplicationSupportFolder)/Versions/\(projectID.uuidString)",
            isDirectory: true
        )
        if !FileManager.default.fileExists(atPath: current.path),
           FileManager.default.fileExists(atPath: legacy.path) {
            try FileManager.default.createDirectory(
                at: current.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try FileManager.default.copyItem(at: legacy, to: current)
        }
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        return current
    }
    static func persist(_ revision: ScreenplayRevision, projectID: UUID) throws {
        let directory = try root(for: projectID); let stem = revision.contentHash.isEmpty ? hash(revision.fountainText) : revision.contentHash; let file = directory.appendingPathComponent("\(stem)-\(revision.id.uuidString).json"); let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; let data = try encoder.encode(revision); let tmp = file.appendingPathExtension("tmp-\(UUID().uuidString)"); try data.write(to: tmp, options: .atomic); if FileManager.default.fileExists(atPath: file.path) { _ = try FileManager.default.replaceItemAt(file, withItemAt: tmp) } else { try FileManager.default.moveItem(at: tmp, to: file) }
        let manifest = ScreenplayVersionManifest(id: revision.id, projectID: projectID, title: revision.title, parentID: revision.parentID, createdAt: revision.createdAt, source: revision.source, contentHash: revision.contentHash, snapshotFile: file.lastPathComponent); let mf = directory.appendingPathComponent("\(revision.id.uuidString).manifest.json"); let mt = mf.appendingPathExtension("tmp-\(UUID().uuidString)"); try encoder.encode(manifest).write(to: mt, options: .atomic); if FileManager.default.fileExists(atPath: mf.path) { _ = try FileManager.default.replaceItemAt(mf, withItemAt: mt) } else { try FileManager.default.moveItem(at: mt, to: mf) }
    }
    static func loadManifests(projectID: UUID) throws -> [ScreenplayVersionManifest] { let directory = try root(for: projectID); return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" && $0.lastPathComponent.contains(".manifest") }.compactMap { try? JSONDecoder().decode(ScreenplayVersionManifest.self, from: Data(contentsOf: $0)) }.sorted { $0.createdAt > $1.createdAt } }
    static func loadRevision(_ manifest: ScreenplayVersionManifest, projectID: UUID) throws -> ScreenplayRevision { let directory = try root(for: projectID); return try JSONDecoder().decode(ScreenplayRevision.self, from: Data(contentsOf: directory.appendingPathComponent(manifest.snapshotFile))) }
    static func migrateLegacy(_ workspace: ScreenplayWorkspaceState) throws {
        let directory = try root(for: workspace.projectID)
        let tombstoned = Set(try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "tombstone" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
        let manifests = try loadManifests(projectID: workspace.projectID)
        var merged = workspace.revisions.filter { !tombstoned.contains($0.id) }
        for manifest in manifests where !tombstoned.contains(manifest.id) {
            // A manifest is only admitted after its content-addressed snapshot
            // decodes successfully; a half-written pair cannot poison migration.
            let revision = try loadRevision(manifest, projectID: workspace.projectID)
            if let index = merged.firstIndex(where: { $0.id == revision.id }) { merged[index] = revision }
            else { merged.append(revision) }
        }
        for revision in merged where !manifests.contains(where: { $0.id == revision.id }) {
            try persist(revision, projectID: workspace.projectID)
        }
        workspace.revisions = merged.sorted { $0.createdAt > $1.createdAt }
    }
    @discardableResult static func checkpoint(session: ScreenplayStudioSession, title: String, source: String = "manual", sourceOutline: String? = nil) throws -> ScreenplayRevision {
        let revision = try checkpoint(project: session.project, workspace: session.workspace, text: session.text, title: title, source: source, sourceOutline: sourceOutline)
        session.save()
        return revision
    }
    @discardableResult static func checkpoint(project: StoryProject, workspace: ScreenplayWorkspaceState, text: String, title: String, source: String, templateID: String? = nil, parentID: UUID? = nil, metadataRevision: ScreenplayRevision? = nil, candidate: Bool = false, sourceOutline: String? = nil, adoptedScenesData: Data? = nil) throws -> ScreenplayRevision {
        let assignments = candidate ? [] : (metadataRevision?.paragraphAssignments ?? workspace.documentElementAssignments)
        let styles = metadataRevision?.elementStyles ?? workspace.elementStyles
        let document = metadataRevision?.documentOptionsData ?? workspace.documentOptionsData
        var production = metadataRevision?.productionOptionsData ?? workspace.productionOptionsData
        if candidate, var clean = try? JSONDecoder().decode(ScreenplayProductionOptions.self, from: production) {
            clean.revisionMarks = []; clean.tags = []; clean.lockedPages = []
            clean.sceneNumbers = [:]; clean.numberedElements = [:]; clean.omittedScenes = []
            production = try JSONEncoder().encode(clean)
        }
        let outline = sourceOutline ?? metadataRevision?.sourceOutline ?? outlineSnapshot(project)
        let resolvedTemplate = templateID ?? metadataRevision?.templateID
        let generationTemplateData: Data?
        if let historical = metadataRevision?.generationTemplateData {
            generationTemplateData = historical
        } else if let resolvedTemplate,
                  let historical = inheritedTemplateData(templateID: resolvedTemplate, revisions: workspace.revisions) {
            generationTemplateData = historical
        } else {
            generationTemplateData = nil
        }
        let scenes = metadataRevision?.sceneRecordsData ?? (candidate ? freshCandidateSceneRecords(text: text, projectID: workspace.projectID) : workspace.sceneRecordsData)
        let metadata = try metadataData(assignments: assignments, styles: styles, document: document, production: production, outline: outline, templateID: resolvedTemplate, generationTemplateData: generationTemplateData, sceneRecords: scenes)
        let generationJobData = metadataRevision?.generationJobData
        let frozenAnchors = adoptedScenesData ?? metadataRevision?.adoptedScenesData ?? project.currentEpisode?.adoptedScenesData
        let hashValue = hash(text + String(decoding: metadata, as: UTF8.self) + (generationJobData.map { String(decoding: $0, as: UTF8.self) } ?? ""))
        let all = workspace.revisions
        let r = ScreenplayRevision(title: title, fountainText: text, paragraphAssignments: assignments, elementStyles: styles, parentID: parentID ?? metadataRevision?.id ?? project.currentEpisode?.activeRevisionID ?? all.first?.id, source: source, contentHash: hashValue, documentOptionsData: document, productionOptionsData: production, sourceOutline: outline, templateID: resolvedTemplate, generationTemplateData: generationTemplateData, sceneRecordsData: scenes, generationJobData: generationJobData, adoptedScenesData: frozenAnchors)
        try persist(r, projectID: workspace.projectID)
        workspace.revisions = [r] + all
        return r
    }
    private static func freshCandidateSceneRecords(text: String, projectID: UUID) -> Data? {
        let detached = ScreenplayWorkspaceState(projectID: projectID)
        _ = detached.reconcileScenes(FountainParser.scenes(in: text))
        return detached.sceneRecordsData
    }
    static func outlineSnapshot(_ project: StoryProject) -> String {
        _ = project
        return "[]"
    }
    static func inheritedTemplateData(templateID: String?, revisions: [ScreenplayRevision]) -> Data? {
        guard let templateID else { return nil }
        let candidateSources: Set<String> = ["ai-input", "ai-candidate", "ai-batch", "ai-result", "ai-cancelled", "ai-failed"]
        return revisions.first { $0.templateID == templateID && $0.generationTemplateData != nil && !candidateSources.contains($0.source) }?.generationTemplateData
    }

    static func rename(_ id: UUID, title: String, in session: ScreenplayStudioSession) throws {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { throw NSError(domain: "ScreenplayVersionStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "版本名称不能为空"]) }
        var all = session.workspace.revisions
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].title = cleanTitle
        try persist(all[i], projectID: session.workspace.projectID)
        session.workspace.revisions = all
        session.save()
    }
    static func delete(_ id: UUID, in session: ScreenplayStudioSession) throws {
        var all = session.workspace.revisions
        guard all.contains(where: { $0.id == id }) else { return }
        let directory = try root(for: session.workspace.projectID)
        let tombstone = directory.appendingPathComponent("\(id.uuidString).tombstone")
        try Data("deleted".utf8).write(to: tombstone, options: .atomic)
        // The tombstone is durable before the in-memory removal. A later
        // migration therefore cannot resurrect a deliberately deleted version.
        all.removeAll { $0.id == id }
        session.workspace.revisions = all
        if session.isCurrentDocument, session.project.currentEpisode?.activeRevisionID == id {
            session.project.currentEpisode?.activeRevisionID = nil
        }
        let manifest = directory.appendingPathComponent("\(id.uuidString).manifest.json")
        if FileManager.default.fileExists(atPath: manifest.path) { try FileManager.default.removeItem(at: manifest) }
        let snapshots = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasSuffix("-\(id.uuidString).json") }
        for snapshot in snapshots { try FileManager.default.removeItem(at: snapshot) }
        session.save()
    }
}
