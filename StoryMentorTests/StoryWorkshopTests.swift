import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct StoryWorkshopTests {
    private func session() throws -> WorkshopSession {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: root))
    }
    @discardableResult
    private func confirm(_ area: WorkshopArea, in session: WorkshopSession, ordinal: Int = 1, text: String = "作者确定的内容") throws -> UUID {
        let id = try session.add(area, ordinal: ordinal)
        try session.edit(id, text: text)
        try session.lock(id)
        return id
    }
    private func foundation(_ session: WorkshopSession) throws {
        try confirm(.conflict, in: session, text: "许照要保住照相馆，高启明要拆掉它，失败就失去父亲留下的原始证据。")
        try confirm(.characters, in: session, text: "许照，修复师，主动查明真相。")
        try confirm(.world, in: session, text: "老街照相馆。没有超自然能力，纸面记录必须有来源。")
        try confirm(.events, in: session, text: "先抢出底片，再拒绝签字。")
    }
    private func readyManuscript(_ session: WorkshopSession, sourceText: String = "") throws -> UUID {
        var spec = session.document.spec; spec.episodeCount = 2; spec.targetBodyCharacters = 700
        try session.saveSpec(spec)
        try foundation(session)
        try confirm(.outline, in: session, text: "第1集，保住底片并拒绝拆迁。")
        try confirm(.scenes, in: session, text: "内. 照相馆 - 夜。许照与沈芸对峙，结束时底片由许照持有。")
        return try session.add(.manuscript, sourceText: sourceText)
    }
    private var manuscript: String {
        let action = "她把信封推到桌沿又推回去抬手挡住妹妹伸来的手门外有人敲门。"
        let line = "这封信我等了很多年你今天必须说清楚。"
        return "第1集\n\n内. 照相馆 - 夜\n\n" + Array(repeating: "\(action)\n\n@许照\n\(line)", count: 14).joined(separator: "\n\n")
    }
    private func idle(_ session: WorkshopSession) async throws {
        for _ in 0..<2000 {
            if !session.busy { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("共创请求未结束")
    }

    @Test func authorMustUnlockBeforeAnyLockedTextOrTitleCanChange() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try confirm(.characters, in: session, text: "她要追回信件，他要销毁信件。")
        #expect(throws: WorkbenchError.self) { try session.edit(id, text: "被AI改写") }
        #expect(throws: WorkbenchError.self) { try session.edit(id, title: "被AI改名") }
        #expect(throws: WorkbenchError.self) { try session.archive(id, archived: true) }
        try session.unlock(id)
        try session.edit(id, text: "她要公开信件，他要销毁信件。")
        #expect(session.card(id)?.versions.first?.text == "她要追回信件，他要销毁信件。")
        try session.lock(id)
        #expect(session.card(id)?.versions.count == 2)
        #expect(session.card(id)?.lock?.number == 2)
    }

    @Test func anyElementCanBeConfirmedOrDraftedWithoutOtherTypes() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try confirm(.ending, in: session, text: "她最终选择留下。")
        #expect(session.card(id)?.lock != nil)
        let outline = try session.add(.outline)
        let client = WorkshopClient(proposal: "先试写第一集方案，其他人物待定。")
        _ = try await WorkshopAIService.respond(card: session.card(outline)!, document: session.document,
            drafting: true, store: session.store, client: client)
        #expect(client.calls == [.workshopDraft])
        #expect(session.document.cards(in: .conflict).isEmpty)
    }

    @Test func oneRoleLockDoesNotLockOtherRolesOrWholeArea() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        try confirm(.conflict, in: session)
        let a = try confirm(.characters, in: session, text: "许照主动求证。")
        let b = try session.add(.characters)
        try session.edit(b, text: "还在讨论的反派。")
        #expect(WorkshopPolicy.state(of: session.card(a)!, in: session.document) == .locked)
        #expect(WorkshopPolicy.state(of: session.card(b)!, in: session.document) == .draft)
        let prompt = try PromptAssembler.prepare(task: .workshopDiscuss, input: "讨论", store: session.store)
        #expect(prompt.preview.contains("许照主动求证"))
        #expect(prompt.preview.contains("还在讨论的反派"))
        #expect(prompt.preview.contains("状态：讨论中"))
        #expect(prompt.preview.contains("状态：已锁定 · 第1集"))
    }

    @Test func onlyExplicitBasisReferencesNeedReviewAndLocksRemainProtected() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let rule = try confirm(.world, in: session, text: "不能预知未来。")
        let event = try session.add(.events)
        try session.setLinks(event, links: [.init(sourceID: rule, role: .basis)])
        try session.edit(event, text: "她找到父亲生前写下的信。")
        try session.lock(event)
        let scene = try session.add(.scenes)
        try session.setLinks(scene, links: [.init(sourceID: event, role: .basis)])
        try session.edit(scene, text: "女儿在照相馆拆开信。")
        try session.lock(scene)
        let unrelated = try confirm(.characters, in: session)
        try session.unlock(rule)
        #expect(WorkshopPolicy.state(of: session.card(event)!, in: session.document) == .needsReview)
        #expect(WorkshopPolicy.state(of: session.card(scene)!, in: session.document) == .needsReview)
        #expect(WorkshopPolicy.state(of: session.card(unrelated)!, in: session.document) == .locked)
        #expect(WorkshopPolicy.lockedContext(session.document).contains("等待作者复核"))
        #expect(session.card(event)?.activeLockID != nil)
        #expect(throws: WorkbenchError.self) { try session.edit(event, text: "偷偷改写") }
        try session.lock(rule)
        #expect(throws: WorkbenchError.self) { try session.lock(scene) }
        try session.lock(event)
        #expect(WorkshopPolicy.state(of: session.card(scene)!, in: session.document) == .needsReview)
        try session.lock(scene)
        #expect(WorkshopPolicy.state(of: session.card(scene)!, in: session.document) == .locked)
    }

    @Test func aSceneCanStartWithoutAnOutlineAndRelatedDraftsDoNotBlockConfirmation() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let secret = try session.add(.information)
        try session.edit(secret, text: "尚在探索的秘密")
        let scene = try session.add(.scenes, ordinal: 2)
        try session.setLinks(scene, links: [.init(sourceID: secret, role: .related)])
        try session.edit(scene, text: "在厨房试写一场对话。")
        try session.lock(scene)
        try session.edit(secret, text: "秘密改变")
        #expect(WorkshopPolicy.state(of: session.card(scene)!, in: session.document) == .locked)
    }

    @Test func changingLengthOnlyRequiresReviewOfManuscriptsAndTheirReferences() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try readyManuscript(session)
        try session.edit(id, text: manuscript)
        try session.lock(id)
        var spec = session.document.spec; spec.targetDurationSeconds = 120
        try session.saveSpec(spec)
        #expect(WorkshopPolicy.state(of: session.document.cards(in: .characters)[0], in: session.document) == .locked)
        #expect(WorkshopPolicy.state(of: session.document.cards(in: .outline)[0], in: session.document) == .locked)
        #expect(WorkshopPolicy.state(of: session.card(id)!, in: session.document) == .needsReview)
    }

    @Test func brainstormingCannotAutoApplyEvenIfProviderReturnsAProposal() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try confirm(.conflict, in: session, text: "作者的冲突")
        let client = WorkshopClient(proposal: "模型擅自改写的冲突")
        session.start(id, message: "这个冲突还能怎么加强？", drafting: false, sourceText: "", client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(session.card(id)?.draft == "作者的冲突")
        #expect(session.card(id)?.lock?.text == "作者的冲突")
        #expect(session.card(id)?.proposal == nil)
        #expect(session.card(id)?.messages.count == 2)
        #expect(client.calls.first == .workshopDiscuss)
    }

    @Test func organizingAndAcceptingAProposalStillRequiresAnExplicitAuthorLock() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try session.add(.conflict)
        let client = WorkshopClient(proposal: "许照想保住店，高启明要强拆。")
        session.start(id, message: "就选保店这个方向。", drafting: true, sourceText: "", client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(session.card(id)?.draft == "")
        #expect(session.card(id)?.activeLockID == nil)
        try session.applyProposal(id)
        #expect(session.card(id)?.draft == "许照想保住店，高启明要强拆。")
        #expect(session.card(id)?.activeLockID == nil)
        try session.lock(id)
        #expect(session.card(id)?.activeLockID != nil)
        let restored = try WorkshopSession(projectID: session.document.projectID, store: session.store)
        #expect(restored.card(id)?.messages.count == 2)
        #expect(restored.card(id)?.lock?.text == session.card(id)?.lock?.text)
    }

    @Test func aiMayAskForAMissingDecisionInsteadOfInventingAManuscript() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try session.add(.manuscript)
        let client = WorkshopClient(proposal: nil)
        session.start(id, message: "先写一集，但我还没想好人物为何拆信。", drafting: true, sourceText: "", client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(session.card(id)?.messages.count == 2)
        #expect(session.card(id)?.proposal == nil)
        #expect(session.card(id)?.draft.isEmpty == true)
        #expect(!session.status.contains("提案已保存"))
    }

    @Test func aReplyCannotReplaceTheDraftAfterItChangesDuringTheRequest() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try session.add(.conflict)
        let client = WorkshopClient(proposal: "过时的提案")
        client.onCall = { try session.edit(id, text: "作者在等待中修改了选择") }
        session.start(id, message: "整理一下", drafting: true, sourceText: "", client: client)
        try await idle(session)
        #expect(session.card(id)?.draft == "作者在等待中修改了选择")
        #expect(session.card(id)?.proposal == nil)
        #expect(!session.error.isEmpty)
        let urls = try FileManager.default.contentsOfDirectory(at: session.store.url("workshop/responses"), includingPropertiesForKeys: nil)
        #expect(urls.count == 1) // Paid response remains available for recovery.
    }

    @Test func archivingAnUnrelatedExplorationDoesNotBlockOtherElements() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let event = try confirm(.events, in: session)
        let unused = try session.add(.scenes)
        try session.archive(unused, archived: true)
        try WorkshopPolicy.requireReady(session.card(event)!, in: session.document)
        #expect(WorkshopPolicy.state(of: session.card(event)!, in: session.document) == .locked)
        try session.archive(unused, archived: false)
        #expect(session.document.cards(in: .scenes).contains { $0.id == unused })
    }

    @Test func aStaleSessionCannotOverwriteAnotherWriterAndCorruptedLocksAreRejected() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try confirm(.characters, in: session)
        let other = try WorkshopSession(projectID: session.document.projectID, store: session.store)
        try session.unlock(id)
        #expect(throws: WorkbenchError.self) { try other.unlock(id) }
        try session.lock(id)
        var json = try session.store.read(WorkshopStore.path)
        json = json.replacingOccurrences(of: "作者确定的内容", with: "外部悄悄修改")
        try session.store.write(json, to: WorkshopStore.path)
        #expect(throws: WorkbenchError.self) { try WorkshopStore.existing(session.store) }
    }

    @Test func legacyLockChangesDoNotInvalidateIndependentNewElements() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try confirm(.conflict, in: session)
        _ = try session.store.lock(.opening, text: "作者在历史资料中重新确认了开局")
        try session.reload()
        #expect(WorkshopPolicy.state(of: session.card(id)!, in: session.document) == .locked)
    }

    @Test func manuscriptNeedsTheChosenLengthAndDurationBeforeItCanBeLocked() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try readyManuscript(session)
        try session.edit(id, text: manuscript)
        try session.lock(id)
        try session.unlock(id)
        try session.edit(id, text: manuscript + "\n\n" + String(repeating: "她推开门，又把门关上。\n\n", count: 80))
        #expect(throws: WorkbenchError.self) { try session.lock(id) }
    }

    @Test func adoptionUsesTheConfirmedEpisodeAndProtectsLaterEditorChanges() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(id: session.document.projectID, title: "逐项共创")
        context.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        try context.save()
        let id = try readyManuscript(session)
        try session.edit(id, text: manuscript)
        try session.lock(id)
        do {
            try await WorkshopAIService.adopt(id, session: session, project: project, context: context)
            Issue.record("未检查剧情不能采用")
        } catch {}
        _ = try await WorkshopPlotReviewService.review(session.card(id)!, text: manuscript, document: session.document,
            store: session.store, sourceTexts: [1: ""], client: PlotCheckClient())
        try await WorkshopAIService.adopt(id, session: session, project: project, context: context)
        #expect(project.screenplayText == FountainParser.finalDraftEditorText(manuscript))
        #expect(project.episodes.count == 1)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let cues = state.documentElementAssignments.filter { $0.textFingerprint == "许照" }
        #expect(!cues.isEmpty)
        #expect(cues.allSatisfy { $0.elementStyleID == ScreenplayElementStyleID.character })
        #expect(state.documentElementAssignments.contains { $0.elementStyleID == ScreenplayElementStyleID.dialogue })
        #expect(session.card(id)?.adoptedTextHash == LockedBundleStore.hash(project.screenplayText))
        // Re-adopting the identical normalized manuscript must be a no-op.
        try await WorkshopAIService.adopt(id, session: session, project: project, context: context)
        project.screenplayText += "\n\n作者后来补写的动作。"
        do {
            try await WorkshopAIService.adopt(id, session: session, project: project, context: context)
            Issue.record("不能覆盖作者后来手改的正文")
        } catch {}
        #expect(project.screenplayText.contains("作者后来补写的动作"))
    }
}

@MainActor
private final class WorkshopClient: StoryAICompleting {
    var calls: [StoryAITask] = []
    var onCall: (() throws -> Void)?
    let proposal: String?
    init(proposal: String?) { self.proposal = proposal }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        calls.append(task)
        _ = try PromptAssembler.prepare(task: task, input: input, store: store)
        try onCall?()
        let data = try JSONEncoder().encode(WorkshopAIReply(reply: "可以比较保店和追索证据两个方向，你更想看哪一种？", proposal: proposal))
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }
}
