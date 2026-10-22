import Foundation
import SwiftData

@MainActor
enum ProjectPersistenceStore {
    /// repairGraph 重建孤儿剧本工作区时用的标题前缀。识别它只认标题：用户一旦
    /// 给项目改过名，就说明他打算留下这个项目，不该再被当成垃圾清掉。
    static let recoveredProjectTitlePrefix = "恢复的剧本项目"

    static func isRecoveredProject(_ project: StoryProject) -> Bool {
        project.title.hasPrefix(recoveredProjectTitlePrefix)
    }

    /// 已删除项目的墓碑。repairGraph 里「孤儿工作区 → 恢复成项目」本意是给旧版本
    /// 残留兜底，但它分不清「老残留」和「用户刚删掉的项目」，于是删掉的项目会原地
    /// 复活。只要求每处删除都记得清工作区太脆——漏一处就复发（比如将来要加的
    /// 删除分集）。这里把删过的 UUID 记下来，让 repairGraph 对它们永不恢复，
    /// 把「复活」从「每处都得写对」变成结构上不可能。
    static let tombstonedProjectIDsKey = "StoryMentor.tombstonedProjectIDs"

    static func tombstonedProjectIDs() -> Set<UUID> {
        let raw = UserDefaults.standard.array(forKey: tombstonedProjectIDsKey) as? [String] ?? []
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    static func addTombstones(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let merged = tombstonedProjectIDs().union(ids)
        UserDefaults.standard.set(
            merged.map(\.uuidString).sorted(),
            forKey: tombstonedProjectIDsKey
        )
    }

    /// 旧版本把「从没真正选过颜色」的默认值存成了纯白。现在页面底色统一由
    /// ScreenplayEditorPalette 提供护眼色，这批存量数据要还原成「未指定」。
    /// 之所以不做在 ScreenplayDocumentOptions 的解码器里：那样每次解码都会顺手
    /// 吃掉用户后来**主动**选的纯白，等于这个选项永远存不下来。改成只跑一次。
    static let didMigrateLegacyWhitePageColorKey = "StoryMentor.didMigrateLegacyWhitePageColor"

    @discardableResult
    static func migrateLegacyWhitePageColors(in context: ModelContext) throws -> Bool {
        guard !UserDefaults.standard.bool(forKey: didMigrateLegacyWhitePageColorKey) else { return false }
        let states = try context.fetch(FetchDescriptor<ScreenplayWorkspaceState>())
        var changed = false
        for state in states where !state.documentOptionsData.isEmpty {
            guard var options = try? JSONDecoder().decode(
                ScreenplayDocumentOptions.self,
                from: state.documentOptionsData
            ) else { continue }
            let hex = options.pageColorHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard hex.uppercased() == "FFFFFF" else { continue }
            options.pageColorHex = ""
            guard let data = try? JSONEncoder().encode(options) else { continue }
            state.documentOptionsData = data
            changed = true
        }
        UserDefaults.standard.set(true, forKey: didMigrateLegacyWhitePageColorKey)
        return changed
    }

    static func transaction(
        in context: ModelContext,
        _ changes: () throws -> Void
    ) throws {
        do {
            try context.transaction(block: changes)
        } catch {
            context.rollback()
            throw error
        }
    }

    static func savePendingChanges(in context: ModelContext, save: (() throws -> Void)? = nil) throws {
        // Keep the legacy project fields as an active-document projection. The
        // equality checks in captureCurrent avoid touching SwiftData on every
        // keystroke when the editor is already writing the same values.
        let projects = try context.fetch(FetchDescriptor<StoryProject>())
        projects.forEach { StoryEpisodeStore.captureCurrent(project: $0) }
        guard context.hasChanges else { return }
        // Autosave shares this context with other writing windows. A failed
        // disk write must leave all author edits available for retry/export.
        // Explicit model transactions retain their own rollback policy above.
        if let save { try save() } else { try context.save() }
    }

    /// 某一集已经有的剧本工作区状态（元素指定、样式、版本快照都在这里）。
    /// 从没打开过的集返回 nil，这里不新建。
    static func existingScreenplayState(
        documentID: UUID,
        in context: ModelContext
    ) throws -> ScreenplayWorkspaceState? {
        let descriptor = FetchDescriptor<ScreenplayWorkspaceState>(
            predicate: #Predicate { $0.projectID == documentID },
            sortBy: [
                SortDescriptor(\ScreenplayWorkspaceState.updatedAt, order: .reverse),
                SortDescriptor(\ScreenplayWorkspaceState.createdAt, order: .forward)
            ]
        )
        return try context.fetch(descriptor).first
    }

    static func screenplayState(
        for project: StoryProject,
        in context: ModelContext
    ) throws -> ScreenplayWorkspaceState {
        if project.projectFormat == .shortDrama {
            if project.targetPages != 1 { project.targetPages = 1 }
            if project.currentEpisode?.targetPages != 1 { project.currentEpisode?.targetPages = 1 }
        }
        let projectID = project.currentDocumentID
        let descriptor = FetchDescriptor<ScreenplayWorkspaceState>(
            predicate: #Predicate { $0.projectID == projectID },
            sortBy: [
                SortDescriptor(\ScreenplayWorkspaceState.updatedAt, order: .reverse),
                SortDescriptor(\ScreenplayWorkspaceState.createdAt, order: .forward)
            ]
        )
        let matches = try context.fetch(descriptor)
        guard let canonical = matches.first else {
            let state = ScreenplayWorkspaceState(projectID: projectID)
            try ScreenplayProjectFormatStore.configureIfNeeded(state, for: project.projectFormat)
            context.insert(state)
            return state
        }

        for duplicate in matches.dropFirst() {
            try canonical.validatePayloads()
            try duplicate.validatePayloads()
            canonical.absorbLegacyDuplicate(duplicate)
            context.delete(duplicate)
        }
        canonical.migrateLegacyElementStyleDefaultsIfNeeded()
        canonical.migrateLegacyParagraphElementAssignmentsIfNeeded(
            in: project.currentEpisode?.bodyText ?? project.screenplayText
        )
        canonical.migrateLegacyDocumentElementAssignmentsIfNeeded(
            in: project.currentEpisode?.bodyText ?? project.screenplayText
        )
        try ScreenplayProjectFormatStore.configureIfNeeded(canonical, for: project.projectFormat)
        if !AppRuntime.usesIsolatedData {
            ScreenplayElementCatalog.adoptIfNeeded(canonical.elementStyles)
        }
        return canonical
    }

    @discardableResult
    static func repairGraph(
        projects: [StoryProject],
        in context: ModelContext
    ) throws -> Bool {
        let allWorkspaceStates = try context.fetch(
            FetchDescriptor<ScreenplayWorkspaceState>()
        )

        for state in allWorkspaceStates {
            try state.validatePayloads()
            state.migrateLegacyElementStyleDefaultsIfNeeded()
        }

        var projectsByID: [UUID: StoryProject] = [:]
        for project in projects {
            projectsByID[project.id] = project
            _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        }
        let episodeDocumentIDs = Set(projects.flatMap { $0.episodes.map(\.id) })
        let tombstones = tombstonedProjectIDs()
        for state in allWorkspaceStates {
            if let project = projectsByID[state.projectID] {
                state.migrateLegacyParagraphElementAssignmentsIfNeeded(
                    in: project.screenplayText
                )
                state.migrateLegacyDocumentElementAssignmentsIfNeeded(
                    in: project.screenplayText
                )
            } else if let episode = projects.flatMap(\.episodes).first(where: { $0.id == state.projectID }) {
                state.migrateLegacyParagraphElementAssignmentsIfNeeded(in: episode.bodyText)
                state.migrateLegacyDocumentElementAssignmentsIfNeeded(in: episode.bodyText)
            }
        }
        var changed = false

        // 墓碑里的孤儿工作区不恢复，直接回收——用户当初就是主动删掉它的。
        for state in allWorkspaceStates
        where projectsByID[state.projectID] == nil
            && !episodeDocumentIDs.contains(state.projectID)
            && tombstones.contains(state.projectID) {
            context.delete(state)
            changed = true
        }

        func recoverProject(
            id: UUID,
            title: String,
            sourceTitle: String = "",
            sourceText: String = "",
            createdAt: Date = .now,
            updatedAt: Date = .now,
            note: String
        ) -> StoryProject {
            if let existing = projectsByID[id] { return existing }
            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let project = StoryProject(
                id: id,
                title: cleanTitle.isEmpty ? "恢复的故事项目" : cleanTitle,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
            context.insert(project)
            projectsByID[id] = project
            changed = true
            return project
        }

        for state in allWorkspaceStates where projectsByID[state.projectID] == nil
            && !episodeDocumentIDs.contains(state.projectID)
            && !tombstones.contains(state.projectID) {
            let shortID = String(state.projectID.uuidString.prefix(8)).uppercased()
            _ = recoverProject(
                id: state.projectID,
                title: "\(recoveredProjectTitlePrefix) · \(shortID)",
                createdAt: state.createdAt,
                updatedAt: state.updatedAt,
                note: "由旧版本孤立剧本工作区自动恢复；剧本文字与版本记录均保留原项目 UUID。"
            )
        }

        // 上面已经回收掉的墓碑状态要排除：对已删除对象调用 absorbLegacyDuplicate
        // 没有意义，重复合并只该在还活着的状态之间做。
        let reclaimableStates = Set(
            allWorkspaceStates.filter {
                projectsByID[$0.projectID] == nil
                    && !episodeDocumentIDs.contains($0.projectID)
                    && tombstones.contains($0.projectID)
            }.map(\.persistentModelID)
        )
        let statesByProject = Dictionary(
            grouping: allWorkspaceStates.filter { !reclaimableStates.contains($0.persistentModelID) },
            by: \.projectID
        )
        for matches in statesByProject.values where matches.count > 1 {
            let ordered = matches.sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.createdAt < $1.createdAt
            }
            guard let canonical = ordered.first else { continue }
            for duplicate in ordered.dropFirst() {
                canonical.absorbLegacyDuplicate(duplicate)
                context.delete(duplicate)
            }
            changed = true
        }

        return changed
    }

    static func delete(
        project: StoryProject,
        in context: ModelContext
    ) throws {
        let projectID = project.id
        // 这里刻意不套 transaction(_:)。SwiftData 会在 transaction 的 block 结束时
        // 自动提交，而提交这批删除时会在框架内部触发断言崩溃（实测：删除项目时
        // 崩在 context.transaction 的提交路径上，栈里是 _assertionFailure）。
        // 改动前的裸 modelContext.delete 从没崩过，所以沿用那条路径：直接改，
        // 由调用方统一 savePendingChanges —— 它保存失败时会 rollback，
        // 一样不会留下半截状态。
        let documentIDs = Set([projectID] + project.episodes.map(\.id))
        // 先立墓碑再删：这样哪怕这次漏删了某个工作区，repairGraph 也不会
        // 把它当成残留再恢复成「恢复的剧本项目」。
        addTombstones(documentIDs)
        let states = try context.fetch(FetchDescriptor<ScreenplayWorkspaceState>())
        for state in states where documentIDs.contains(state.projectID) && !state.isDeleted {
            context.delete(state)
        }
        if !project.isDeleted {
            context.delete(project)
        }
    }
}

enum ProjectPersistenceError: LocalizedError {
    case missingProject(UUID)
    case missingEpisode(UUID)
    case invalidEpisodeTitle

    var errorDescription: String? {
        switch self {
        case .missingProject(let projectID):
            "项目 \(projectID.uuidString) 不存在，已停止保存以避免产生孤立数据。"
        case .missingEpisode(let id): "分集 \(id.uuidString) 不存在。"
        case .invalidEpisodeTitle: "分集名称不能为空。"
        }
    }
}

@MainActor
private extension ScreenplayWorkspaceState {
    func validatePayloads() throws {
        if !metadataData.isEmpty {
            _ = try PersistentPayloadCodec.decodeRequired(
                [ScreenplaySceneMetadata].self,
                from: metadataData,
                label: "ScreenplayWorkspaceState.metadata"
            )
        }
        if !sceneRecordsData.isEmpty {
            _ = try PersistentPayloadCodec.decodeRequired(
                [ScreenplaySceneRecord].self,
                from: sceneRecordsData,
                label: "ScreenplayWorkspaceState.sceneRecords"
            )
        }
        if !revisionsData.isEmpty {
            _ = try PersistentPayloadCodec.decodeRequired(
                [ScreenplayRevision].self,
                from: revisionsData,
                label: "ScreenplayWorkspaceState.revisions"
            )
        }
        if !reviewRoundsData.isEmpty {
            _ = try PersistentPayloadCodec.decodeRequired(
                [ScreenplayReviewRound].self,
                from: reviewRoundsData,
                label: "ScreenplayWorkspaceState.reviewRounds"
            )
        }
        if !elementStylesData.isEmpty {
            _ = try PersistentPayloadCodec.decodeRequired(
                [ScreenplayElementStyleDefinition].self,
                from: elementStylesData,
                label: "ScreenplayWorkspaceState.elementStyles"
            )
        }
    }

    func absorbLegacyDuplicate(_ duplicate: ScreenplayWorkspaceState) {
        metadata = merged(metadata, duplicate.metadata, id: \.id)
        paragraphElementAssignmentsVersion = max(
            paragraphElementAssignmentsVersion,
            duplicate.paragraphElementAssignmentsVersion
        )
        sceneRecords = merged(sceneRecords, duplicate.sceneRecords, id: \.id)
            .sorted { $0.order < $1.order }
        revisions = merged(revisions, duplicate.revisions, id: \.id)
            .sorted { $0.createdAt > $1.createdAt }
        reviewRounds = merged(reviewRounds, duplicate.reviewRounds, id: \.id)
            .sorted { $0.createdAt > $1.createdAt }

        if updatedAt < duplicate.updatedAt {
            activeSceneIndex = duplicate.activeSceneIndex
            activeSceneID = duplicate.activeSceneID
            generationStatus = duplicate.generationStatus
            generationCompletedScenes = duplicate.generationCompletedScenes
            generationTotalScenes = duplicate.generationTotalScenes
            generationCurrentScene = duplicate.generationCurrentScene
            generationMessage = duplicate.generationMessage
            generationStartedAt = duplicate.generationStartedAt
            generationFinishedAt = duplicate.generationFinishedAt
            if !duplicate.elementStylesData.isEmpty {
                elementStylesData = duplicate.elementStylesData
                elementStyleDefaultsVersion = duplicate.elementStyleDefaultsVersion
            }
        }
        createdAt = min(createdAt, duplicate.createdAt)
        updatedAt = max(updatedAt, duplicate.updatedAt)
    }

    func merged<Element, ID: Hashable>(
        _ primary: [Element],
        _ secondary: [Element],
        id: KeyPath<Element, ID>
    ) -> [Element] {
        var seen = Set<ID>()
        return (primary + secondary).filter {
            seen.insert($0[keyPath: id]).inserted
        }
    }
}
