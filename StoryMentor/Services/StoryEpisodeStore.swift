import Foundation
import SwiftData

@MainActor
enum StoryEpisodeStore {
    @discardableResult
    static func ensureLegacyEpisode(project: StoryProject, in context: ModelContext) -> StoryEpisode {
        if let existing = project.episodes.first(where: { $0.id == project.id }) {
            if project.activeEpisodeID == nil { project.activeEpisodeID = existing.id }
            // Only a genuinely legacy, single-document project may seed the
            // episode from the project projection. Never copy the active
            // episode's projection into episode one after a split exists.
            return existing
        }
        // Episode one of a split project carries the project's ID. Once the
        // author deletes it, the remaining episodes are the project: a legacy
        // episode is made only for a project that has no episode at all.
        if let remaining = project.currentEpisode ?? project.episodes.min(by: { $0.ordinal < $1.ordinal }) {
            if project.activeEpisodeID == nil { project.activeEpisodeID = remaining.id }
            return remaining
        }
        let episode = StoryEpisode(id: project.id, ordinal: 1,
            title: project.title.isEmpty ? "第 1 集" : project.title,
            bodyText: project.screenplayText, targetPages: project.targetPages)
        episode.project = project; project.episodes.append(episode)
        context.insert(episode); project.activeEpisodeID = episode.id
        return episode
    }

    /// Paper text for a one-episode project; the active episode body otherwise.
    static func textToSplit(project: StoryProject) -> String {
        let paper = project.screenplayText
        let body = project.currentEpisode?.bodyText ?? ""
        if project.episodes.count <= 1 {
            if !paper.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return paper }
            return body
        }
        if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return body }
        return paper
    }

    enum SplitAttempt: Sendable {
        case applied(Int)
        case notEnoughMarkers
        case alreadyMultipleEpisodes
    }

    /// Splits the current single-episode draft. Multi-episode projects are left untouched.
    static func splitSingleEpisodeProject(
        project: StoryProject,
        in context: ModelContext
    ) throws -> SplitAttempt {
        guard project.episodes.count <= 1 else { return .alreadyMultipleEpisodes }
        guard let parts = EpisodeMarkerSplitter.split(textToSplit(project: project)) else {
            return .notEnoughMarkers
        }
        let count = try applySplitEpisodes(project: project, parts: parts, in: context)
        return .applied(count)
    }

    /// Replaces the single episode with `parts`, binds `episodeSources`, and leaves episode 1 active.
    @discardableResult
    static func applySplitEpisodes(
        project: StoryProject,
        parts: [EpisodeMarkerPart],
        in context: ModelContext
    ) throws -> Int {
        guard parts.count >= 2 else { return project.episodes.count }
        guard project.episodes.count <= 1 else { throw EpisodeSplitError.alreadyMultipleEpisodes }
        let legacy = ensureLegacyEpisode(project: project, in: context)
        guard project.episodes.count == 1 else { throw EpisodeSplitError.alreadyMultipleEpisodes }

        legacy.ordinal = 1
        var sources: [EpisodeSourceBinding] = []
        func bind(_ episode: StoryEpisode, _ part: EpisodeMarkerPart) {
            episode.title = part.title
            episode.bodyText = part.body
            episode.sourceFileName = part.sourceFileName
            episode.sourceFormat = .fountain
            episode.updatedAt = .now
            sources.append(EpisodeSourceBinding(
                episodeId: episode.id.uuidString,
                ordinal: episode.ordinal,
                title: episode.title,
                sourceFileName: part.sourceFileName,
                sourcePath: "",
                format: .fountain,
                embeddedText: part.body
            ))
        }
        bind(legacy, parts[0])
        project.activeEpisodeID = legacy.id
        project.screenplayText = parts[0].body
        for part in parts.dropFirst() {
            let episode = createEpisode(project: project, title: part.title, in: context)
            bind(episode, part)
        }
        project.episodeSources = sources
        project.screenplayText = parts[0].body
        project.activeEpisodeID = legacy.id
        clearDocumentAssignments(project: project, in: context)
        project.touch()
        try context.save()
        return parts.count
    }

    private static func clearDocumentAssignments(project: StoryProject, in context: ModelContext) {
        let projectID = project.currentDocumentID
        let descriptor = FetchDescriptor<ScreenplayWorkspaceState>(
            predicate: #Predicate { $0.projectID == projectID }
        )
        guard let state = try? context.fetch(descriptor).first else { return }
        state.documentElementAssignments = []
    }

    static func createEpisode(project: StoryProject, title: String, in context: ModelContext) -> StoryEpisode {
        _ = ensureLegacyEpisode(project: project, in: context)
        let ordinal = (project.episodes.map(\.ordinal).max() ?? 0) + 1
        let episode = StoryEpisode(ordinal: ordinal, title: title.isEmpty ? "第 \(ordinal) 集" : title,
                                   targetPages: project.projectFormat.targetPages)
        episode.project = project; project.episodes.append(episode); context.insert(episode)
        project.touch(); return episode
    }

    /// Opening a planned episode does not require writing the preceding episodes.
    static func openPlannedEpisode(_ ordinal: Int, project: StoryProject, store: LockedBundleStore, in context: ModelContext) throws -> StoryEpisode {
        let spec = try SeriesPlanPolicy.spec(store)
        guard (1...spec.episodeCount).contains(ordinal) else { throw WorkbenchError.message("集号超出全剧规格。") }
        if let existing = project.episodes.first(where: { $0.ordinal == ordinal }) {
            return try activate(episodeID: existing.id, project: project, in: context)
        }
        _ = ensureLegacyEpisode(project: project, in: context)
        let episode = StoryEpisode(ordinal: ordinal, title: "第 \(ordinal) 集", targetPages: project.projectFormat.targetPages)
        episode.project = project; project.episodes.append(episode); context.insert(episode)
        project.touch()
        return try activate(episodeID: episode.id, project: project, in: context)
    }

    static func activate(episodeID: UUID, project: StoryProject, in context: ModelContext) throws -> StoryEpisode {
        ScreenplayEditorSync.flush(projectID: project.id)
        let current = ensureLegacyEpisode(project: project, in: context)
        captureCurrent(project: project)
        // Persist the old editor projection before touching the target payload.
        try context.save()
        guard let next = project.episodes.first(where: { $0.id == episodeID }) else {
            throw ProjectPersistenceError.missingEpisode(episodeID)
        }
        var selected: StoryEpisode?
        try ProjectPersistenceStore.transaction(in: context) {
            project.activeEpisodeID = next.id; project.screenplayText = next.bodyText
            project.targetPages = next.targetPages
            project.touch(); current.updatedAt = .now; selected = next
        }
        guard let selected else { throw ProjectPersistenceError.missingEpisode(episodeID) }
        return selected
    }

    static func captureCurrent(project: StoryProject) {
        guard let episode = project.currentEpisode else { return }
        if episode.bodyText != project.screenplayText { episode.bodyText = project.screenplayText }
        if episode.targetPages != project.targetPages { episode.targetPages = project.targetPages }
    }

    static func rename(_ episode: StoryEpisode, title: String, project: StoryProject) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw ProjectPersistenceError.invalidEpisodeTitle }
        episode.title = clean; episode.updatedAt = .now; project.touch()
    }

    /// The timeline is keyed by episode number, so its cards move with the
    /// episodes. They are renumbered first: if that cannot be saved, nothing moves.
    static func reorder(_ episode: StoryEpisode, to ordinal: Int, project: StoryProject) throws {
        let clamped = max(1, min(ordinal, project.episodes.count))
        let old = episode.ordinal
        guard clamped != old else { return }
        ScreenplayEditorSync.flush(projectID: project.id)
        let store = try LockedBundleStore.project(project.id)
        if var plan = try SeriesStoryPlanStore.read(store: store), plan.timeline.contains(where: { $0.episode != nil }) {
            plan.renumberEpisodes { value in
                if value == old { return clamped }
                if old < clamped && value > old && value <= clamped { return value - 1 }
                if old > clamped && value >= clamped && value < old { return value + 1 }
                return value
            }
            try SeriesStoryPlanStore.write(plan, store: store)
            ScreenplayEditorSync.notePlanChanged(projectID: project.id)
        }
        for item in project.episodes where item.id != episode.id {
            if old < clamped && item.ordinal > old && item.ordinal <= clamped { renumber(item, to: item.ordinal - 1) }
            if old > clamped && item.ordinal >= clamped && item.ordinal < old { renumber(item, to: item.ordinal + 1) }
        }
        renumber(episode, to: clamped); project.touch()
    }

    /// 「第3集」 and 「第 3 集」 are names the app gives, so they follow the
    /// number when an episode moves; a title the author chose stays as written.
    private static func renumber(_ episode: StoryEpisode, to ordinal: Int) {
        let old = episode.ordinal
        guard old != ordinal else { return }
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title == "第\(old)集" { episode.title = "第\(ordinal)集" }
        else if title == "第 \(old) 集" { episode.title = "第 \(ordinal) 集" }
        episode.ordinal = ordinal
    }

    struct Deletion: Equatable {
        /// Ordinals the removed episodes had, in order.
        var ordinals: [Int]
        /// Every episode went, so a blank 第 1 集 was made to write in.
        var madeBlankEpisode: Bool
        /// Project-folder path holding the removed texts, when any had text.
        var backupFolder: String?
    }

    /// Removes episodes. Later episodes move up into the gap (an ordinal drops
    /// by the number of removed episodes before it, so planned gaps stay) and
    /// the timeline follows them; cards planned for a removed episode go to
    /// 未定集. Each removed text and its 正文整理 is first copied into
    /// `deleted-episodes/` in the project folder. Their workspaces are deleted
    /// and tombstoned so startup repair cannot bring one back as a recovered
    /// project. A project always keeps one episode to write in.
    @discardableResult
    static func delete(_ targets: [StoryEpisode], project: StoryProject, in context: ModelContext,
                       store override: LockedBundleStore? = nil, digests: StoryDigestCoordinator? = nil) throws -> Deletion {
        let ids = Set(targets.map(\.id)).intersection(project.episodes.map(\.id))
        guard !ids.isEmpty else { return Deletion(ordinals: [], madeBlankEpisode: false, backupFolder: nil) }
        ScreenplayEditorSync.flush(projectID: project.id)
        captureCurrent(project: project)
        let store = try override ?? LockedBundleStore.project(project.id)
        let removed = project.episodes.filter { ids.contains($0.id) }.sorted { $0.ordinal < $1.ordinal }
        let survivors = project.episodes.filter { !ids.contains($0.id) }.sorted { $0.ordinal < $1.ordinal }
        let ordinals = removed.map(\.ordinal)

        // What goes away is kept as plain files first.
        let folder = try backupFolder(in: store)
        var keptFiles = false
        for episode in removed {
            let text = episode.id == project.currentDocumentID ? project.screenplayText : episode.bodyText
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try store.write(text, to: "\(folder)/\(backupName(for: episode)).fountain")
                keptFiles = true
            }
            let digest = try store.url(StoryDigestStore.path(for: episode.id))
            if FileManager.default.fileExists(atPath: digest.path) {
                let target = try store.url("\(folder)/\(StoryDigestStore.path(for: episode.id))")
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: digest, to: target)
                keptFiles = true
            }
        }

        // The open episode must be one that stays.
        var blank: StoryEpisode?
        if survivors.isEmpty {
            let made = createEpisode(project: project, title: "", in: context)
            _ = try activate(episodeID: made.id, project: project, in: context)
            blank = made
        } else if ids.contains(project.currentDocumentID) {
            let open = project.currentEpisode?.ordinal ?? 0
            if let next = survivors.first(where: { $0.ordinal > open }) ?? survivors.last {
                _ = try activate(episodeID: next.id, project: project, in: context)
            }
        }

        func shifted(_ ordinal: Int) -> Int { ordinal - ordinals.filter { $0 < ordinal }.count }
        let gone = Set(ordinals)
        if var plan = try SeriesStoryPlanStore.read(store: store), plan.timeline.contains(where: { $0.episode != nil }) {
            for index in plan.timeline.indices {
                guard let episode = plan.timeline[index].episode else { continue }
                plan.timeline[index].episode = gone.contains(episode) ? nil : shifted(episode)
            }
            plan.normalizeTimeline()
            try SeriesStoryPlanStore.write(plan, store: store)
            ScreenplayEditorSync.notePlanChanged(projectID: project.id)
        }

        // Not inside transaction(): see ProjectPersistenceStore.delete(project:).
        ProjectPersistenceStore.addTombstones(ids.subtracting([project.id]))
        let states = try context.fetch(FetchDescriptor<ScreenplayWorkspaceState>())
        for state in states where ids.contains(state.projectID) && !state.isDeleted {
            context.delete(state)
        }
        project.episodes.removeAll { ids.contains($0.id) }
        for episode in removed { context.delete(episode) }
        for episode in survivors { renumber(episode, to: shifted(episode.ordinal)) }
        if let blank { renumber(blank, to: 1) }
        let sources = project.episodeSources
        if !sources.isEmpty {
            let ordinalsByID = Dictionary(project.episodes.map { ($0.id.uuidString, $0.ordinal) }, uniquingKeysWith: { first, _ in first })
            project.episodeSources = sources.compactMap { binding in
                guard let ordinal = ordinalsByID[binding.episodeId] else { return nil }
                var kept = binding
                kept.ordinal = ordinal
                return kept
            }
        }
        project.touch()
        try ProjectPersistenceStore.savePendingChanges(in: context)
        (digests ?? StoryDigestCoordinator.shared).load(projectID: project.id, store: store)
        return Deletion(ordinals: ordinals, madeBlankEpisode: blank != nil, backupFolder: keptFiles ? folder : nil)
    }

    /// `deleted-episodes/20261020-194851`, local time; a second deletion in
    /// the same second gets its own folder.
    private static func backupFolder(in store: LockedBundleStore) throws -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "deleted-episodes/\(formatter.string(from: .now))"
        var folder = base
        var suffix = 2
        while FileManager.default.fileExists(atPath: try store.url(folder).path) {
            folder = "\(base)-\(suffix)"
            suffix += 1
        }
        return folder
    }

    private static func backupName(for episode: StoryEpisode) -> String {
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "-")
        let label = "第\(episode.ordinal)集"
        guard !title.isEmpty, title != label, title != "第 \(episode.ordinal) 集" else { return label }
        return "\(label)-\(String(title.prefix(30)))"
    }
}

nonisolated enum EpisodeListFormatting {
    /// `1–3、5、8–9`: episode numbers, consecutive runs folded.
    static func ranges(_ ordinals: [Int]) -> String {
        let sorted = Array(Set(ordinals)).sorted()
        guard var start = sorted.first else { return "" }
        var end = start
        var parts: [String] = []
        for ordinal in sorted.dropFirst() {
            if ordinal == end + 1 { end = ordinal; continue }
            parts.append(start == end ? "\(start)" : "\(start)–\(end)")
            start = ordinal
            end = ordinal
        }
        parts.append(start == end ? "\(start)" : "\(start)–\(end)")
        return parts.joined(separator: "、")
    }
}
