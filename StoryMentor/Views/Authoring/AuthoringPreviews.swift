#if DEBUG
import SwiftUI

/// Xcode previews of the paper as the author meets it. Built from a real
/// saved round (policies + store), not from mock UI state.
@MainActor
private enum AuthoringPreviewFixture {
    static let original = """
    INT. 旧公寓 - 夜

    雨打在窗上。林乔把一串钥匙放在桌上。

    周屿
    你真的要走？

    林乔
    钥匙我留下了。

    周屿
    我知道你为什么生气，你只是觉得我从来没有站在你这边，我可以解释。

    林乔拿起外套，走到门口。
    """

    static let candidate = """
    周屿
    （没抬头）
    走吧。

    林乔
    钥匙我留下了。

    周屿把另一把钥匙推到她面前。

    """

    static var selected: String {
        "周屿\n你真的要走？\n\n林乔\n钥匙我留下了。\n\n周屿\n我知道你为什么生气，你只是觉得我从来没有站在你这边，我可以解释。\n\n"
    }

    static func session() -> CreativeRevisionSession {
        let projectID = UUID(), documentID = UUID()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("authoring-preview-\(UUID().uuidString)"))
        let source = CreativeDocumentSnapshot(documentID: documentID, title: "第3集", text: original)
        let range = CreativeTextRange((original as NSString).range(of: selected))
        let intent = CreativeIntent(projectID: projectID, instruction: "这句太懂事了，让他嘴硬，别解释",
                                    scope: [CreativeWriteScope(documentID: documentID, range: range)])
        let session = CreativeRevisionSession(projectID: projectID, documentID: documentID, store: store)
        do {
            var branch = CreativeRevisionBranch(projectID: projectID, documentID: documentID,
                                                sourceDocuments: [source], intent: intent)
            branch = try CreativeRevisionPolicy.beginGeneration(branch, requestText: intent.instruction)
            let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: [source],
                documentID: documentID, range: range, replacement: candidate)
            branch = try CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes,
                reply: "让周屿用一个动作代替解释：他不挽留，只把另一把钥匙推过去。离场保留。",
                source: .ai, requestID: branch.requestID)
            _ = try CreativeRevisionStore.save(branch, store: store, expectedRevision: nil)
            try session.restore(currentDocuments: [source])
            // The fixture saves no request context record; that note is not
            // part of what the author sees after a real stroke.
            session.clearError()
        } catch {
            session.report(error)
        }
        return session
    }

    static func projection(for session: CreativeRevisionSession) -> ProposalProjection? {
        guard let branch = session.branch, let revision = branch.activeRevision,
              let range = session.capturedRange else { return nil }
        return try? ProposalProjection(branchID: branch.id, revisionID: revision.id, baseline: original, range: range)
    }
}

private struct TrialPaperPreview: View {
    @State private var desk = AuthoringDesk()
    @State private var session = AuthoringPreviewFixture.session()
    @State private var controller = FountainEditorController()
    @State private var cursor = FountainCursorContext.action
    @State private var assignments: [ScreenplayParagraphElementAssignment] = []
    @State private var text = ""

    var body: some View {
        let projection = AuthoringPreviewFixture.projection(for: session)
        ZStack(alignment: .bottom) {
            if let projection {
                FountainTextEditor(text: $text, paragraphAssignments: $assignments, cursorContext: $cursor,
                                   elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
                                   controller: controller, focusSceneIndex: -1, zoomScale: 1,
                                   proposalFrame: ProposalEditingFrame(prefixUTF16: projection.prefixUTF16,
                                       suffixUTF16: projection.suffixUTF16, original: projection.original),
                                   bottomOverlayInset: 130)
                    .background(ScreenplayEditorPalette.page)
                ProposalActionBar(desk: desk, session: session,
                                  changeCount: projection.hunks(candidate: session.candidateDraft).count,
                                  canKeepOnlyHere: true, onKeep: {}, onKeepOnlyHere: {}, onTryAnother: {},
                                  onSendFollowup: {}, onSetAside: {}, onDiscuss: {}, onRetryFromCurrent: {})
                    .padding(.horizontal, 24).padding(.bottom, 14)
            } else {
                Text(session.errorMessage.isEmpty ? "预览数据不可用" : session.errorMessage)
            }
        }
        .onAppear {
            if let projection { text = projection.text(candidate: session.candidateDraft) }
        }
        .frame(width: 1000, height: 820)
    }
}

private struct ComposerPreview: View {
    @State private var desk: AuthoringDesk = {
        let desk = AuthoringDesk()
        desk.composerScope = .insertion
        desk.composerText = "只写他怎么回应，别解释两人的关系"
        desk.isComposing = true
        return desk
    }()
    @State private var controller = FountainEditorController()
    @State private var cursor = FountainCursorContext.action
    @State private var assignments: [ScreenplayParagraphElementAssignment] = []
    @State private var text = AuthoringPreviewFixture.original

    var body: some View {
        ZStack(alignment: .bottom) {
            FountainTextEditor(text: $text, paragraphAssignments: $assignments, cursorContext: $cursor,
                               elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
                               controller: controller, focusSceneIndex: -1, zoomScale: 1, bottomOverlayInset: 110)
                .background(ScreenplayEditorPalette.page)
            VStack(spacing: 10) {
                AuthoringStatusPill(systemImage: "sparkles", text: "正在试这一笔… 可以继续写。", isWorking: true,
                                    secondaryTitle: "停止", secondaryAction: {})
                StrokeComposerBar(desk: desk, scopes: [.selection, .insertion, .scene, .continuation],
                                  scopeDetail: "插在光标所在段落之后，前后原文不动", errorMessage: "",
                                  onSend: {}, onCancel: {})
            }
            .padding(.horizontal, 24).padding(.bottom, 14)
        }
        .frame(width: 1000, height: 760)
    }
}

#Preview("纸面试稿") { TrialPaperPreview() }
#Preview("试一笔") { ComposerPreview() }
#endif
