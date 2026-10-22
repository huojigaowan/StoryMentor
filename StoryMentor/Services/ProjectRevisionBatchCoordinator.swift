import AppKit
import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class ProjectRevisionBatchCoordinator {
    let projectID: UUID
    let store: LockedBundleStore
    private(set) var batch: ProjectRevisionBatch
    private(set) var activeItemID: UUID?
    private(set) var error = ""
    private(set) var readable = true

    init(projectID: UUID, store: LockedBundleStore) {
        self.projectID = projectID; self.store = store
        batch = ProjectRevisionBatch(projectID: projectID)
        reload()
    }

    func reload() {
        do {
            batch = try ProjectRevisionBatchStore.load(projectID: projectID, store: store)
                ?? ProjectRevisionBatch(projectID: projectID)
            readable = true; error = ""; activeItemID = nil
        } catch { self.error = error.localizedDescription; readable = false }
    }

    func report(_ problem: Error) { error = problem.localizedDescription }

    @discardableResult
    func add(report: ProjectReviewResult, form: WritingForm) throws -> [UUID] {
        try requireReadable()
        guard let reference = UnifiedDocumentReference(url: report.referenceURL),
              (report.reviewProjectID ?? reference.projectID) == projectID,
              !report.sourceText.isEmpty, report.sourceText.utf16.count <= LibraryAIService.maximumSelectionUTF16 else {
            throw WorkbenchError.message("这份审阅结果的项目或原文范围无效，未加入修改清单。")
        }
        let verified = report.evidence.filter {
            !$0.quote.isEmpty && report.sourceText.contains($0.quote)
        }
        let proposals: [(quote: String, instruction: String)] = verified.isEmpty
            ? [(report.sourceText, "根据以下观察提出修改，保留原有事实与文风：\n" + report.reply)]
            : verified.map { ($0.quote, $0.note.isEmpty ? report.reply : $0.note) }
        var next = batch
        var ids: [UUID] = []
        for proposal in proposals {
            let key = LockedBundleStore.hash(report.stepID + "\n" + proposal.quote + "\n" + proposal.instruction)
            if let existing = next.items.first(where: { $0.sourceKey == key }) { ids.append(existing.id); continue }
            let now = Date.now
            let instruction = String(proposal.instruction.prefix(3_500))
            let item = ProjectRevisionItem(id: UUID(), sourceKey: key, reportID: report.stepID,
                reference: reference, reviewProjectID: projectID, title: report.title, sourceHash: report.sourceHash,
                sourceExcerpt: report.sourceText, quote: proposal.quote, instruction: instruction,
                form: form, createdAt: now, updatedAt: now)
            next.items.append(item); ids.append(item.id)
        }
        if next != batch { try save(next) }
        return ids
    }

    func updateInstruction(_ id: UUID, text: String) throws {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf16.count <= 4_000 else { throw WorkbenchError.message("请填写 4,000 字符以内的修改要求。") }
        try change(id) { item in
            guard item.allowsPreparation, item.phase != .generating else { throw WorkbenchError.message("这项正在处理或已经采用，请先完成当前操作。") }
            item.instruction = value; item.phase = .queued
            item.preparedAt = nil; item.preparedSourceHash = nil; item.trialID = nil
        }
    }

    func skip(_ id: UUID) throws {
        try change(id) { item in
            guard item.receipt == nil, item.phase != .generating else { throw WorkbenchError.message("这项正在试写或已有采用回执，不能隐藏处理结果。") }
            item.phase = .skipped
        }
        if activeItemID == id { activeItemID = nil }
    }

    func markResolved(_ id: UUID) throws {
        try change(id) { item in
            guard item.receipt == nil, item.phase != .generating else { throw WorkbenchError.message("这项仍有试稿或采用结果待核对。") }
            item.phase = .resolved
            item.message = "作者已在原文中核对并手动处理。此标记本身没有修改正文。"
        }
    }

    /// Preparation is a UI operation only. The ordinary send button owns any
    /// subsequent model request, and the ordinary keep button owns adoption.
    func prepare(itemID: UUID, editor: LibraryEditorSession, session: LibraryAISession,
                 currentProjectID: UUID) throws {
        guard currentProjectID == projectID,
              let view = editor.textView, view.isEditable, !view.hasMarkedText(),
              session.canSend else { throw WorkbenchError.message("请在对应项目的可编辑文稿中完成输入后，再带入这项修改。") }
        let current = try editor.captureAIContext()
        guard session.sheetID == current.sheetID else { throw WorkbenchError.message("当前试写面板对应另一篇文稿。") }
        let snapshot = try preparedSnapshot(itemID: itemID, snapshot: current)
        guard session.sheetID == snapshot.sheetID,
              let offset = editor.sheetStart?(snapshot.sheetID) else { throw WorkbenchError.message("当前编辑器不是这项修改对应的文稿。") }
        let selected = NSRange(location: offset + snapshot.selection.location, length: snapshot.selection.length)
        view.setSelectedRange(selected); view.scrollRangeToVisible(selected)
        editor.focus()
        session.refreshCapture(snapshot: snapshot)
        guard let item = batch.items.first(where: { $0.id == itemID }) else { return }
        session.action = .rewrite; session.instruction = item.instruction; session.form = item.form
        try session.flush()
    }

    /// Exact, unique quotation matching is safe after unrelated edits; a changed
    /// or repeated quote requires an explicit selection by the author.
    func preparedSnapshot(itemID: UUID, snapshot: LibraryAIEditorSnapshot) throws -> LibraryAIEditorSnapshot {
        try requireReadable()
        guard let item = batch.items.first(where: { $0.id == itemID }), item.allowsPreparation,
              item.reference.kind == .librarySheet, item.reference.projectID == projectID,
              item.reference.documentID == snapshot.sheetID else {
            throw WorkbenchError.message("请先打开这项对应的文库文稿；剧本与资料请在原文中审阅。")
        }
        let range = try Self.resolve(item, in: snapshot)
        _ = try LibraryAIService.prepare(action: .rewrite, sheetID: snapshot.sheetID, title: item.title,
            text: snapshot.text, range: CreativeTextRange(range), instruction: item.instruction, form: item.form)
        try change(itemID) {
            $0.phase = .prepared; $0.preparedAt = .now; $0.preparedSourceHash = snapshot.contentHash
            $0.trialID = nil; $0.message = "已选中原文并带入要求；点“试一笔”才调用模型。"
        }
        activeItemID = itemID
        return LibraryAIEditorSnapshot(sheetID: snapshot.sheetID, text: snapshot.text, selection: CreativeTextRange(range))
    }

    static func resolve(_ item: ProjectRevisionItem, in snapshot: LibraryAIEditorSnapshot) throws -> NSRange {
        let text = snapshot.text as NSString
        let selection = snapshot.selection.nsRange
        if selection.location >= 0, selection.length > 0, NSMaxRange(selection) <= text.length,
           text.substring(with: selection).utf16.elementsEqual(item.quote.utf16) { return selection }
        func unique(_ needle: String, within range: NSRange) -> NSRange? {
            let found = text.range(of: needle, options: .literal, range: range)
            guard found.location != NSNotFound else { return nil }
            let next = found.location + 1
            let remainder = NSRange(location: next, length: NSMaxRange(range) - next)
            guard text.range(of: needle, options: .literal, range: remainder).location == NSNotFound else { return nil }
            return found
        }
        let all = NSRange(location: 0, length: text.length)
        let context = unique(item.sourceExcerpt, within: all)
        if let found = unique(item.quote, within: context ?? all) { return found }
        throw WorkbenchError.message("原句已修改、缺失或出现多次。请先核对原文；相同原句可手动选中后再次带入。")
    }

    /// Call on trial revision changes. A manually created trial with a different
    /// instruction, source, project or excerpt is never attached to this batch.
    func observe(session: LibraryAISession, snapshot: LibraryAIEditorSnapshot?) {
        guard readable, let trial = session.trial else { return }
        do {
            let linked = batch.items.first { $0.trialID == trial.id }
            let candidate = linked ?? batch.items.first { item in
                guard item.id == activeItemID, let preparedAt = item.preparedAt else { return false }
                return trial.createdAt >= preparedAt && item.reference.documentID == session.sheetID
                    && trial.request.sheetID == session.sheetID && trial.request.action == .rewrite
                    && item.preparedSourceHash == trial.request.sourceHash
                    && item.quote.utf16.elementsEqual(trial.request.selectedText.utf16)
                    && item.instruction == trial.request.instruction
                    && (trial.request.projectContext == nil || trial.request.projectContext?.projectID == projectID)
            }
            guard let item = candidate, item.reference.projectID == projectID,
                  item.reference.documentID == session.sheetID, trial.request.sheetID == session.sheetID,
                  item.preparedSourceHash == trial.request.sourceHash,
                  trial.request.action == .rewrite, trial.request.instruction == item.instruction,
                  trial.request.selectedText.utf16.elementsEqual(item.quote.utf16),
                  trial.request.projectContext == nil || trial.request.projectContext?.projectID == projectID else { return }
            try change(item.id) { current in
                current.trialID = trial.id
                if let receipt = current.receipt {
                    if let snapshot, snapshot.sheetID == current.reference.documentID {
                        if snapshot.contentHash == receipt.afterHash {
                            current.phase = .applied
                            if current.receipt?.completedAt == nil { current.receipt?.completedAt = .now }
                        } else if snapshot.contentHash == receipt.beforeHash {
                            current.phase = trial.phase == .reverted || current.phase == .reverting ? .reverted : .ready
                            if current.phase == .ready { current.receipt = nil }
                        } else if [.applying, .reverting].contains(current.phase) {
                            current.phase = .conflict; current.message = "正文与采用前后版本均不符，请人工核对；不会重复写入。"
                        }
                    }
                    return
                }
                switch trial.phase {
                case .generating: current.phase = .generating
                case .ready: current.phase = .ready
                case .interrupted, .feedback: current.phase = .prepared; current.message = trial.message
                case .applying, .applied, .reverted:
                    current.phase = .conflict
                    current.message = "这份试稿没有批次采用回执。正文保持现状，请在试稿历史中核对。"
                }
            }
        } catch { report(error) }
    }

    /// Save a bounded receipt before the existing LibraryAIWorkspace.adopt call.
    /// A failure here must stop that adoption; no second document authority exists.
    func prepareAdoption(session: LibraryAISession, snapshot: LibraryAIEditorSnapshot) throws {
        try requireReadable()
        guard let trial = session.trial,
              let item = batch.items.first(where: { $0.trialID == trial.id }) else { return }
        guard item.reference.documentID == snapshot.sheetID, session.sheetID == snapshot.sheetID,
              item.reference.projectID == projectID, trial.request.action == .rewrite,
              trial.request.sheetID == snapshot.sheetID, trial.request.sourceHash == item.preparedSourceHash,
              trial.request.projectContext == nil || trial.request.projectContext?.projectID == projectID,
              trial.request.instruction == item.instruction,
              trial.request.selectedText.utf16.elementsEqual(item.quote.utf16), session.canAdopt else {
            throw WorkbenchError.message("试稿与修改清单的项目、原句或要求不同，未采用。")
        }
        let request = try LibraryAISelectionAnchor.rebased(trial.request, onto: snapshot.text)
        let original = (snapshot.text as NSString).substring(with: request.range.nsRange)
        let expected = (snapshot.text as NSString).replacingCharacters(in: request.range.nsRange, with: session.candidateDraft)
        let receipt = ProjectRevisionItem.Receipt(trialID: trial.id, beforeHash: snapshot.contentHash,
            afterHash: LockedBundleStore.hash(expected), range: request.range, original: original,
            replacement: session.candidateDraft, preparedAt: .now)
        try change(item.id) { $0.receipt = receipt; $0.phase = .applying; $0.message = "" }
    }

    /// Native, undoable reverse edit. Whole-document equality is deliberate:
    /// subsequent author edits are never silently erased by a batch rollback.
    func revert(itemID: UUID, editor: LibraryEditorSession, sheet: LibrarySheet,
                model: LibraryWorkspaceModel, context: ModelContext) throws {
        guard !sheet.isDeleted, !LibraryStore.isInTrash(sheet), sheet.modelContext === context,
              (sheet.group?.root.id ?? sheet.id) == projectID else { throw WorkbenchError.message("这篇文稿已离开项目或不可编辑。") }
        model.publishAll()
        try LibraryStore.save(context)
        let snapshot = try editor.captureAIContext()
        try revert(itemID: itemID, snapshot: snapshot) { range, replacement in
            try editor.applyAIReplacement(snapshot: snapshot, range: range, replacement: replacement) { id, text in
                guard id == sheet.id, !sheet.isDeleted, !LibraryStore.isInTrash(sheet) else {
                    throw WorkbenchError.message("撤回时文稿已不再可编辑。")
                }
                let previousText = sheet.text, previousCounts = sheet.statistics
                let previousDate = sheet.updatedAt, previousGoal = sheet.goalData
                var goals: [(LibraryGroup, Data)] = []
                var group = sheet.group
                var seen = Set<UUID>()
                while let node = group, seen.insert(node.id).inserted { goals.append((node, node.goalData)); group = node.parent }
                do {
                    LibraryGoals.noteDayStart(before: sheet)
                    sheet.replaceText(with: text)
                    try LibraryStore.save(context)
                } catch {
                    sheet.text = previousText; sheet.updateCounts(previousCounts)
                    sheet.updatedAt = previousDate; sheet.goalData = previousGoal
                    for (group, goal) in goals { group.goalData = goal }
                    throw error
                }
            }
        }
    }

    func revert(itemID: UUID, snapshot: LibraryAIEditorSnapshot,
                apply: (CreativeTextRange, String) throws -> String) throws {
        try requireReadable()
        guard let item = batch.items.first(where: { $0.id == itemID }), let receipt = item.receipt,
              item.reference.documentID == snapshot.sheetID,
              [.applied, .reverting, .conflict].contains(item.phase) else {
            throw WorkbenchError.message("请打开已采用项对应的文稿后再撤回。")
        }
        if snapshot.contentHash == receipt.beforeHash {
            try change(itemID) { $0.phase = .reverted; $0.message = "已确认正文处于采用前版本，没有再次写入。" }
            return
        }
        guard snapshot.contentHash == receipt.afterHash else {
            try change(itemID) { $0.phase = .conflict; $0.message = "采用后正文又有修改，自动撤回会覆盖后续内容。请对照此项原文手动处理。" }
            throw WorkbenchError.message("采用后正文已变化，未撤回任何内容。")
        }
        let range = CreativeTextRange(location: receipt.range.location, length: receipt.replacement.utf16.count)
        try LibraryAIObjectPolicy.validateRange(range.nsRange, in: snapshot.text as NSString)
        guard (snapshot.text as NSString).substring(with: range.nsRange).utf16.elementsEqual(receipt.replacement.utf16) else {
            throw WorkbenchError.message("采用回执的文字范围不符，未撤回。")
        }
        let expected = (snapshot.text as NSString).replacingCharacters(in: range.nsRange, with: receipt.original)
        guard LockedBundleStore.hash(expected) == receipt.beforeHash else { throw WorkbenchError.message("撤回结果无法与原文核对，未写入。") }
        try change(itemID) { $0.phase = .reverting }
        let actual = try apply(range, receipt.original)
        guard actual.utf16.elementsEqual(expected.utf16) else { throw WorkbenchError.message("撤回返回结果不符，请核对当前正文；不会自动重试。") }
        try change(itemID) { $0.phase = .reverted; $0.message = "已撤回这一处，编辑器的撤销仍然可用。" }
    }

    private func change(_ id: UUID, edit: (inout ProjectRevisionItem) throws -> Void) throws {
        try requireReadable()
        var next = batch
        guard let index = next.items.firstIndex(where: { $0.id == id }) else { throw WorkbenchError.message("修改清单中没有这项记录。") }
        try edit(&next.items[index])
        guard next.items[index] != batch.items[index] else { return }
        next.items[index].updatedAt = .now
        try save(next)
    }

    private func save(_ next: ProjectRevisionBatch) throws {
        batch = try ProjectRevisionBatchStore.save(next, store: store)
        error = ""
    }

    private func requireReadable() throws {
        guard readable else { throw WorkbenchError.message("修改清单读取失败，请先恢复原文件或重新载入；不会覆盖原记录。") }
    }
}
