import Foundation
import SwiftData

struct ScreenplayWritingReviewPresentation: Identifiable {
    let reference: UnifiedDocumentReference
    let store: LockedBundleStore
    var id: String { reference.id }
}

/// Proofreading uses the same live editor and native undo transaction as an
/// accepted writing trial. Notes themselves remain in the independent store.
@MainActor
enum ScreenplayWritingReviewAdapter {
    static func capture(reference: UnifiedDocumentReference, session: ScreenplayStudioSession) throws -> WritingReviewCapture {
        guard reference.kind == .screenplayEpisode, reference.projectID == session.project.id,
              reference.documentID == session.project.currentEpisode?.id, session.isCurrentDocument,
              !session.editor.hasMarkedText, let text = session.editor.flushEditing() else {
            throw WorkbenchError.message("请在批注所属剧本中完成输入后重试。")
        }
        let range = session.editor.selectedRange
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= text.utf16.count, range.length <= text.utf16.count - range.location else {
            throw WorkbenchError.message("正文选区已改变，请重新选择。")
        }
        return WritingReviewCapture(snapshot: UnifiedDocumentSnapshot(reference: reference,
            title: session.project.currentEpisode?.title ?? session.project.title, text: text,
            updatedAt: session.project.currentEpisode?.updatedAt ?? session.project.updatedAt),
            selection: CreativeTextRange(range))
    }

    static func apply(captured: WritingReviewCapture, range: CreativeTextRange, replacement: String,
                      session: ScreenplayStudioSession, save: (() throws -> Void)? = nil) throws {
        let current = try capture(reference: captured.snapshot.reference, session: session)
        guard current.snapshot.sourceHash == captured.snapshot.sourceHash,
              current.snapshot.text.utf16.elementsEqual(captured.snapshot.text.utf16),
              range.location >= 0, range.length >= 0, range.location != NSNotFound,
              range.location <= current.snapshot.text.utf16.count,
              range.length <= current.snapshot.text.utf16.count - range.location,
              let swiftRange = Range(range.nsRange, in: current.snapshot.text),
              NSRange(swiftRange, in: current.snapshot.text) == range.nsRange else {
            throw WorkbenchError.message("正文或建议范围已改变，请按当前文字重新核对。")
        }
        let before = current.snapshot.text
        let after = (before as NSString).replacingCharacters(in: range.nsRange, with: replacement)
        // Save pre-existing author edits first. A later failure restores only
        // fields this operation owns, never the shared context's other documents.
        try session.modelContext.save()
        let project = session.project, workspace = session.workspace
        let episode = project.currentEpisode
        let projectDate = project.updatedAt, episodeDate = episode?.updatedAt
        let stateDate = workspace.updatedAt
        let assignments = workspace.documentElementAssignmentsData
        let production = workspace.productionOptionsData, options = workspace.documentOptionsData
        do {
            try session.editor.applyCreativeReplacementTransaction(baseline: before, range: range.nsRange,
                replacement: replacement, actionName: "采用校对建议") {
                guard let actual = session.editor.flushEditing(), actual.utf16.elementsEqual(after.utf16) else {
                    throw WorkbenchError.message("编辑器未接受完整建议，已恢复原文。")
                }
                project.screenplayText = after; episode?.bodyText = after
                project.updatedAt = .now; episode?.updatedAt = .now; workspace.updatedAt = .now
                if let save { try save() } else { try session.modelContext.save() }
            }
        } catch {
            project.screenplayText = before; episode?.bodyText = before
            project.updatedAt = projectDate
            if let episodeDate { episode?.updatedAt = episodeDate }
            workspace.updatedAt = stateDate
            workspace.documentElementAssignmentsData = assignments
            workspace.productionOptionsData = production; workspace.documentOptionsData = options
            throw error
        }
    }
}
