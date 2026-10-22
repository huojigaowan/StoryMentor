import Foundation
import SwiftData
import UniformTypeIdentifiers

extension Notification.Name {
    /// One import entry. The menu, the editor, and the overview all open this.
    static let storyMentorImportScript = Notification.Name("StoryMentor.importScript")
    static let storyMentorScriptAnalysis = Notification.Name("StoryMentor.scriptAnalysis")
}

/// Reads one screenplay file and turns it into drafts. It does not lock or adopt.
@MainActor
enum ScriptIntake {
    static let characterLimit = 1_000_000
    static let statusPath = "research/import-status.txt"
    static let elementsPath = "research/elements.json"

    struct SceneSlice: Equatable, Sendable {
        var episode: Int
        var scene: Int
        var heading: String
        var summary: String
        var text: String
        var startLine: Int
        var endLine: Int
        var names: [String]
    }

    struct Document: Equatable, Sendable {
        var fileName: String
        var text: String
        var parts: [EpisodeMarkerPart]
        var scenes: [SceneSlice]
    }

    /// Keep the typed interchange result until the author chooses whether to
    /// open the document or merely extract reference text from it.
    struct ImportedSource {
        let fileName: String
        let text: String
        let finalDraft: FinalDraftImportResult?
        let originalData: Data?
    }

    struct Elements: Codable, Equatable, Sendable {
        var logline: String
        var synopsis: String
        var charactersMarkdown: String
        var outlineMarkdown: String
        var scenes: [SceneNote]
        var source: String
    }

    struct SceneNote: Codable, Equatable, Sendable {
        var episode: Int
        var scene: Int
        var heading: String
        var summary: String
    }

    struct Result: Equatable, Sendable {
        var fileName: String
        var episodeCount: Int
        var sceneCount: Int
        var wroteBodies: Bool
        var wroteCharacterDraft: Bool
        var wroteOutlineDraft: Bool
        var usedAPI: Bool
        var summary: String
    }

    static var contentTypes: [UTType] {
        // 文本类型要列全：NSOpenPanel 会把类型不在列表里的文件置灰，txt 与 md 常被这样误判。
        var types: [UTType] = [.plainText, .text, .utf8PlainText, .utf16PlainText, .markdown, .pdf, .fountainScript, .finalDraftDocument]
        for ext in ["md", "markdown", "txt", "fountain", "docx", "fdx"] {
            if let type = UTType(filenameExtension: ext) { types.append(type) }
        }
        return types
    }

    static func read(url: URL) throws -> String {
        try LogicAuditService.importText(url, characterLimit: characterLimit)
    }

    static func readSource(url: URL) throws -> ImportedSource {
        guard url.pathExtension.lowercased() == "fdx" else {
            return ImportedSource(fileName: url.lastPathComponent, text: try read(url: url),
                                  finalDraft: nil, originalData: nil)
        }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let document = try FinalDraftXMLImporter.parse(data: data)
        guard document.fountainText.count <= characterLimit else {
            throw WorkbenchError.message("文稿超过 \(characterLimit) 字，请先拆开再导入。")
        }
        return ImportedSource(fileName: url.lastPathComponent, text: document.fountainText,
                              finalDraft: document, originalData: data)
    }

    /// An FDX is one document. Do not split it at textual episode headings:
    /// paragraph assignments and production ranges belong to this exact body.
    @discardableResult
    static func importFinalDraft(_ source: ImportedSource, project: StoryProject,
                                 context: ModelContext, store: LockedBundleStore) throws -> Bool {
        guard let imported = source.finalDraft, textIsEmpty(project) else { return false }
        if let bytes = source.originalData {
            let url = try store.url("research/source-original.fdx")
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: .atomic)
        }
        try store.write(source.text, to: "research/source-original.md")
        try store.write(source.text, to: "research/source.md")
        try store.write(source.fileName, to: "research/source-name.txt")
        try store.write(imported.lossReport.detailLines.joined(separator: "\n"), to: "research/fdx-import-report.txt")
        try ProjectPersistenceStore.transaction(in: context) {
            _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
            guard let episode = project.currentEpisode else { throw WorkbenchError.message("未能建立导入文稿。") }
            let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
            // Finish old default migrations before assigning external paper and
            // element settings. Opening a Letter document must keep Letter.
            state.migrateLegacyElementStyleDefaultsIfNeeded()
            project.screenplayText = imported.fountainText
            episode.bodyText = imported.fountainText
            episode.sourceFileName = source.fileName
            episode.sourceFormat = .fdx
            episode.importLoss = imported.lossReport
            state.documentElementAssignments = imported.paragraphAssignments
            if !imported.elementStyles.isEmpty { state.elementStyles = imported.elementStyles }
            var options = imported.documentOptions
            options.projectFormat = project.projectFormat
            if !imported.titlePageText.isEmpty {
                options.titlePageText = imported.titlePageText
                options.titlePageEnabled = true
            }
            state.documentOptionsData = try JSONEncoder().encode(options)
            let overrides = ScreenplayScenes.headingOverrides(assignments: state.documentElementAssignments,
                                                              styles: state.elementStyles)
            let scenes = FountainParser.scenes(in: imported.fountainText, overrides: overrides)
            let records = state.reconcileScenes(scenes)
            let headings = FountainParser.paragraphs(in: imported.fountainText).filter { !$0.trimmedText.isEmpty }
            var production = imported.productionOptions ?? .standard
            production.sceneNumbers = [:]
            for (paragraphOffset, number) in imported.sceneNumbers where headings.indices.contains(paragraphOffset) {
                let line = headings[paragraphOffset].index
                if let scene = scenes.firstIndex(where: { $0.startLine == line }), records.indices.contains(scene) {
                    production.sceneNumbers[records[scene].id.uuidString] = number
                }
            }
            state.productionOptionsData = try JSONEncoder().encode(production)
            project.touch()
            try context.save()
        }
        ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: project.screenplayText, resetAssignments: false)
        return true
    }

    /// Imported drafts often mark action with triangles and other symbols.
    /// Those are not punctuation, and they confuse element formatting.
    /// Brackets and real punctuation stay.
    static func cleaningImportedSymbols(_ text: String) -> String {
        let stripped = String(text.unicodeScalars.compactMap { scalar -> Character? in
            if scalar == "\n" || scalar == "\r" || scalar == "\t" { return Character(scalar) }
            switch scalar.properties.generalCategory {
            case .otherSymbol, .modifierSymbol,
                 .control, .format, .surrogate, .privateUse, .unassigned:
                return nil
            default:
                return Character(scalar)
            }
        })
        return stripped.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
    }

    static func analyze(fileName: String, text: String, cleaningSymbols: Bool = false) -> Document {
        let lineNormalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let normalized = cleaningSymbols ? cleaningImportedSymbols(lineNormalized) : lineNormalized
        let sourceParts = EpisodeMarkerSplitter.split(normalized)
        let parts: [EpisodeMarkerPart]
        if let sourceParts {
            parts = sourceParts.enumerated().map {
                EpisodeMarkerSplitter.renumber($0.element, ordinal: $0.offset + 1)
            }
        } else {
            let single = EpisodeMarkerPart(
                ordinal: 1, title: "第1集", body: normalized, sourceFileName: "第01集.fountain"
            )
            parts = [cleaningSymbols ? EpisodeMarkerSplitter.renumber(single, ordinal: 1) : single]
        }
        var scenes: [SceneSlice] = []
        for part in parts {
            let found = FountainParser.scenes(in: part.body)
            if found.isEmpty {
                scenes.append(SceneSlice(
                    episode: part.ordinal, scene: 1, heading: "未建立场景标题",
                    summary: firstSentence(in: part.body), text: part.body,
                    startLine: 0, endLine: 0, names: []
                ))
                continue
            }
            for (offset, scene) in found.enumerated() {
                scenes.append(SceneSlice(
                    episode: part.ordinal, scene: offset + 1, heading: scene.heading,
                    summary: scene.summary, text: scene.text,
                    startLine: scene.startLine, endLine: scene.endLine,
                    names: speakerNames(in: scene.text, parsed: scene.characterNames)
                ))
            }
        }
        return Document(fileName: fileName, text: parts.map(\.body).joined(), parts: parts, scenes: scenes)
    }

    static func offlineElements(_ document: Document) -> Elements {
        let names = uniqueNames(in: document.scenes)
        let logline = document.scenes.compactMap { scene -> String? in
            let line = scene.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.count >= 4, line != "等待动作发生" else { return nil }
            return String(line.prefix(42))
        }.first ?? "导入稿还没有可概括的动作。"
        let synopsis = document.parts.prefix(3).map { part in
            let line = firstSentence(in: part.body)
            return "第\(part.ordinal)集：\(line.isEmpty ? part.title : line)"
        }.joined(separator: "\n")
        let people = names.isEmpty
            ? "## 待确认人物\n身份：导入稿里还没有单独成行的人物名。待确认。\n"
            : names.map { name in
                "## \(name)\n身份：导入稿里的出场人物。待确认。\n欲望：待确认。\n关系：待确认。\n"
            }.joined(separator: "\n")
        let beats = document.parts.map { part -> String in
            let scene = document.scenes.first { $0.episode == part.ordinal }
            let heading = scene?.heading ?? "未建立场景标题"
            let summary = scene?.summary ?? firstSentence(in: part.body)
            return "## 第\(part.ordinal)集\n开场：\(heading)。\(summary)"
        }.joined(separator: "\n")
        let outline = "一句话：\(logline)\n\n梗概：\n\(synopsis)\n\n\(beats)\n"
        return Elements(
            logline: logline,
            synopsis: synopsis,
            charactersMarkdown: people,
            outlineMarkdown: outline,
            scenes: document.scenes.map {
                SceneNote(episode: $0.episode, scene: $0.scene, heading: $0.heading, summary: $0.summary)
            },
            source: "结构"
        )
    }

    static func extractionInput(_ document: Document) -> String {
        let listing = document.scenes.prefix(80).map {
            "第\($0.episode)集第\($0.scene)场 \($0.heading)｜\($0.summary)"
        }.joined(separator: "\n")
        let sample = String(document.text.prefix(24_000))
        return """
        文件名：\(document.fileName)
        集数：\(document.parts.count)
        场数：\(document.scenes.count)
        结构：
        \(listing)

        正文节选（只根据这些原文提取，不要补写后文没有的情节）：
        \(sample)
        """
    }

    static func decodeElements(_ raw: String, fallback: Elements) -> Elements? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
            text = text.replacingOccurrences(of: "```", with: "")
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = text.data(using: .utf8),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        let characters = payload.characters.trimmingCharacters(in: .whitespacesAndNewlines)
        let outline = payload.outline.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !characters.isEmpty, outline.contains("第"), outline.contains("集") else { return nil }
        let notes = payload.scenes ?? fallback.scenes
        return Elements(
            logline: payload.logline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback.logline : payload.logline,
            synopsis: payload.synopsis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback.synopsis : payload.synopsis,
            charactersMarkdown: characters,
            outlineMarkdown: outline,
            scenes: notes,
            source: "模型"
        )
    }

    static func ingest(
        url: URL,
        project: StoryProject,
        context: ModelContext,
        client: (any StoryAICompleting)? = nil,
        store override: LockedBundleStore? = nil
    ) async throws -> Result {
        let source = try readSource(url: url)
        let text = source.text
        let document = analyze(fileName: url.lastPathComponent, text: text)
        var elements = offlineElements(document)
        var usedAPI = false
        var note = ""
        let store = try override ?? LockedBundleStore.project(project.id)
        try store.write(text, to: "research/source-original.md")
        if let client {
            do {
                let raw = try await client.perform(
                    task: .extractScript, input: extractionInput(document), store: store, revising: nil
                ).content
                if let decoded = decodeElements(raw, fallback: elements) {
                    elements = decoded
                    usedAPI = true
                } else {
                    note = "模型返回的要素不可用，已保留按正文结构提取的结果。"
                }
            } catch {
                note = "模型没有完成提取，已保留按正文结构提取的结果。"
            }
        }
        return try await apply(
            document: document, elements: elements, usedAPI: usedAPI, note: note,
            project: project, context: context, store: store, originalSource: source
        )
    }

    static func apply(
        document: Document,
        elements: Elements,
        usedAPI: Bool,
        note: String = "",
        project: StoryProject,
        context: ModelContext,
        store override: LockedBundleStore? = nil,
        originalSource: ImportedSource? = nil
    ) async throws -> Result {
        let store = try override ?? LockedBundleStore.project(project.id)
        try keepSource(document, store: store)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(elements), as: UTF8.self), to: elementsPath)
        let wroteCharacters = try writeDraft(.characters, text: elements.charactersMarkdown, store: store)
        let wroteOutline = try writeDraft(.outline, text: elements.outlineMarkdown, store: store)
        let wroteBodies: Bool
        if let originalSource, originalSource.finalDraft != nil {
            wroteBodies = try importFinalDraft(originalSource, project: project, context: context, store: store)
        } else {
            wroteBodies = try fillEmptyText(document.parts, project: project, context: context,
                                            sourceFormat: .plainText, sourceFileName: document.fileName)
        }
        var lines = [
            "已读入 \(document.fileName)。",
            "\(document.parts.count) 集，\(document.scenes.count) 场。",
            "分集按原稿出现顺序统一重新编号，重复集号的正文全部保留。",
            usedAPI ? "要素来自模型。" : "要素按正文结构提取。未调用模型。"
        ]
        if wroteBodies {
            lines.append("空白项目已写入分集正文。")
        } else {
            lines.append("项目里已有正文，没有覆盖。")
        }
        if wroteCharacters || wroteOutline {
            lines.append("人设和大纲写在草稿里，还没有锁定。")
        } else {
            lines.append("已有人设或大纲草稿，没有覆盖。要素保存在导入记录里。")
        }
        if !note.isEmpty { lines.append(note) }
        let summary = lines.joined(separator: "")
        try store.write(summary, to: statusPath)
        return Result(
            fileName: document.fileName,
            episodeCount: document.parts.count,
            sceneCount: document.scenes.count,
            wroteBodies: wroteBodies,
            wroteCharacterDraft: wroteCharacters,
            wroteOutlineDraft: wroteOutline,
            usedAPI: usedAPI,
            summary: summary
        )
    }

    /// The source as read and as cleaned for the old whole-script analysis
    /// (导入稿拆解), which reads it from here.
    static func keepSource(_ document: Document, original: String? = nil, store: LockedBundleStore) throws {
        if let original { try store.write(original, to: "research/source-original.md") }
        try store.write(document.text, to: "research/source.md")
        try store.write(document.fileName, to: "research/source-name.txt")
    }

    /// No episode has any text, the open one included.
    static func textIsEmpty(_ project: StoryProject) -> Bool {
        !project.episodes.contains { !$0.bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Puts the episodes into 正文 when it has no text at all; otherwise
    /// leaves it alone and returns false.
    static func fillEmptyText(_ parts: [EpisodeMarkerPart], project: StoryProject, context: ModelContext,
                              sourceFormat: EpisodeScriptFormat = .fountain, sourceFileName: String = "") throws -> Bool {
        guard try writeBodiesIfEmpty(parts, project: project, context: context,
                                    sourceFormat: sourceFormat, sourceFileName: sourceFileName) else { return false }
        // The AppKit editor owns a live text buffer separate from SwiftData.
        // Replace it immediately after an empty-project import so a later
        // flush cannot write the pre-import buffer back over episode one.
        ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: project.screenplayText)
        return true
    }

    private static func writeDraft(_ kind: LockKind, text: String, store: LockedBundleStore) throws -> Bool {
        let incoming = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !incoming.isEmpty else { return false }
        if let draft = try? store.read(kind.draftPath) {
            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            let locked = ((try? store.read(kind.path)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, trimmed != locked { return false }
        }
        try store.write(text, to: kind.draftPath)
        return true
    }

    private static func writeBodiesIfEmpty(_ parts: [EpisodeMarkerPart], project: StoryProject, context: ModelContext,
                                          sourceFormat: EpisodeScriptFormat, sourceFileName: String) throws -> Bool {
        guard textIsEmpty(project) else { return false }
        if parts.count >= 2 {
            _ = try StoryEpisodeStore.applySplitEpisodes(project: project, parts: parts, in: context, sourceFormat: sourceFormat)
            return true
        }
        guard let only = parts.first else { return false }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        project.screenplayText = only.body
        project.currentEpisode?.bodyText = only.body
        project.currentEpisode?.title = only.title
        project.currentEpisode?.sourceFormat = sourceFormat
        project.currentEpisode?.sourceFileName = sourceFileName
        project.touch()
        try context.save()
        return true
    }

    /// Fountain only promotes a bare name when the next line looks like speech.
    /// Import still treats a cue line, an @ cue, and `姓名：台词` as a person.
    private static func speakerNames(in text: String, parsed: [String]) -> [String] {
        var seen = parsed
        func add(_ name: String) {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count <= 8, !clean.contains("待定"), !seen.contains(clean) else { return }
            seen.append(clean)
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if FountainParser.isCharacterCue(line) {
                add(FountainParser.strippedCharacterCueName(line))
                continue
            }
            guard let mark = line.firstIndex(where: { $0 == "：" || $0 == ":" }) else { continue }
            let head = String(line[..<mark]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard FountainParser.isCharacterCue(head) else { continue }
            add(FountainParser.strippedCharacterCueName(head))
        }
        return seen
    }

    private static func uniqueNames(in scenes: [SceneSlice]) -> [String] {
        var seen: [String] = []
        for scene in scenes {
            for name in scene.names where !seen.contains(name) && name.count <= 8 && !name.contains("待定") {
                seen.append(name)
            }
        }
        return seen
    }

    private static func firstSentence(in text: String) -> String {
        let line = text.components(separatedBy: .newlines).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first {
            $0.count >= 4 && !FountainParser.isSceneHeading($0) && !$0.hasPrefix("第") && !$0.hasPrefix("#")
        } ?? ""
        return String(line.prefix(42))
    }

    private struct Payload: Codable {
        var logline: String
        var synopsis: String
        var characters: String
        var outline: String
        var scenes: [SceneNote]?
    }
}
