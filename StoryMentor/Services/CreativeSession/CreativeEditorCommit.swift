import Foundation

/// Bridges the pure change policy to the existing live editor, SwiftData and
/// immutable document versions. A prepared JSON receipt is saved by the caller.
@MainActor
enum CreativeEditorCommit {
    typealias VersionWriter = @MainActor (ScreenplayStudioSession, String, String, String, ScreenplayRevision?) throws -> ScreenplayRevision

    @discardableResult
    static func apply(_ prepared: CreativePreparedChange,
                      session: ScreenplayStudioSession,
                      store: LockedBundleStore,
                      elementChoices: [ProposalElementChoice] = [],
                      writeVersion: VersionWriter? = nil) throws -> String {
        let project = session.project
        let workspace = session.workspace
        guard session.isCurrentDocument,
              project.id == prepared.branch.projectID,
              project.currentDocumentID == prepared.branch.documentID,
              prepared.changeSet.operations.count == 1,
              let operation = prepared.changeSet.operations.first,
              operation.documentID == project.currentDocumentID,
              let before = session.editor.flushEditing() else {
            throw WorkbenchError.message("正文或修改范围已切换，原稿未被覆盖。")
        }
        let liveDocuments = CreativeProjectSnapshot.capture(project, liveText: before)
        let checked = try CreativeRevisionPolicy.applying(changeSet: prepared.changeSet,
            intent: prepared.intent, currentDocuments: liveDocuments)
        guard let after = checked[project.currentDocumentID],
              let preparedAfter = prepared.resultTexts[project.currentDocumentID],
              after.utf16.elementsEqual(preparedAfter.utf16),
              (session.project.currentEpisode?.sourceFormat.preservesLiteralText == true
                || FountainParser.finalDraftEditorText(after).utf16.elementsEqual(after.utf16)) else {
            throw WorkbenchError.message("正式正文的格式或写入结果与预览不符，未采用本轮。")
        }
        for lock in try TextSpanLockStore.load(store) {
            let existed = (before as NSString).range(of: lock.excerpt, options: .literal).location != NSNotFound
            let remains = (after as NSString).range(of: lock.excerpt, options: .literal).location != NSNotFound
            if existed && !remains {
                throw WorkbenchError.message("本轮会移除已锁定的原句。候选已保留，请保持该原句后再采用。")
            }
        }

        // First make the author's already-existing edits durable. A subsequent
        // rollback must return to these edits, never to an earlier autosave.
        try ProjectPersistenceStore.savePendingChanges(in: session.modelContext)
        let reverting = prepared.branch.status == .reverting
        let beforeSource = "creative-before:\(prepared.branch.id.uuidString)"
        let restoration = reverting ? workspace.revisions.first {
            $0.source == beforeSource && $0.fountainText.utf16.elementsEqual(after.utf16)
        } : nil
        let activeBefore = project.currentEpisode?.activeRevisionID
        let assignmentsBefore = workspace.documentElementAssignments
        let optionsBefore = workspace.documentOptionsData
        let productionBefore = workspace.productionOptionsData
        let sceneRecordsBefore = workspace.sceneRecordsData
        let adoptedScenesBefore = project.currentEpisode?.adoptedScenesData
        let saveVersion = writeVersion ?? defaultVersionWriter

        _ = try saveVersion(session, before, reverting ? "撤销本轮共创前" : "正文共创 · 采用前",
            reverting ? "creative-before-undo:\(prepared.branch.id.uuidString)" : beforeSource, nil)
        try ProjectPersistenceStore.savePendingChanges(in: session.modelContext)

        do {
            try session.editor.applyCreativeReplacementTransaction(baseline: before, range: operation.range.nsRange,
                replacement: operation.replacement, actionName: reverting ? "撤销本轮共创" : "留下试稿",
                elementChoices: reverting ? [] : elementChoices) {
                try ProjectPersistenceStore.transaction(in: session.modelContext) {
                    guard let actual = session.editor.flushEditing(), actual.utf16.elementsEqual(after.utf16) else {
                        throw WorkbenchError.message("编辑器没有接受完整修改，已恢复写入前的正文。")
                    }
                    project.screenplayText = after
                    project.currentEpisode?.bodyText = after
                    if let restoration {
                        if let assignments = restoration.paragraphAssignments { workspace.documentElementAssignments = assignments }
                        if let options = restoration.documentOptionsData { workspace.documentOptionsData = options }
                        if let production = restoration.productionOptionsData { workspace.productionOptionsData = production }
                        if let records = restoration.sceneRecordsData { workspace.sceneRecordsData = records }
                        project.currentEpisode?.adoptedScenesData = restoration.adoptedScenesData ?? Data()
                    } else {
                        _ = workspace.reconcileScenes(FountainParser.scenes(in: after,
                            overrides: ScreenplayScenes.headingOverrides(assignments: workspace.documentElementAssignments,
                                                                         styles: workspace.elementStyles)))
                    }
                    let version = try saveVersion(session, after,
                        reverting ? "正文共创 · 撤回快照" : "正文共创 · 修改快照",
                        "creative-snapshot:\(prepared.branch.id.uuidString)", restoration)
                    project.currentEpisode?.activeRevisionID = version.id
                    project.touch()
                    workspace.updatedAt = .now
                }
            }
        } catch {
            project.screenplayText = before
            project.currentEpisode?.bodyText = before
            project.currentEpisode?.activeRevisionID = activeBefore
            project.currentEpisode?.adoptedScenesData = adoptedScenesBefore ?? Data()
            workspace.documentElementAssignments = assignmentsBefore
            workspace.documentOptionsData = optionsBefore
            workspace.productionOptionsData = productionBefore
            workspace.sceneRecordsData = sceneRecordsBefore
            throw error
        }
        return after
    }

    private static func defaultVersionWriter(_ session: ScreenplayStudioSession,
        _ text: String, _ title: String, _ source: String,
        _ metadata: ScreenplayRevision?) throws -> ScreenplayRevision {
        try ScreenplayVersionStore.checkpoint(project: session.project, workspace: session.workspace,
            text: text, title: title, source: source, metadataRevision: metadata)
    }
}
