import AppKit
import SwiftData
import SwiftUI

struct StudioPanelRequest: Identifiable {
    let id: String
}

struct ScreenplayPageSlice: Identifiable {
    let id: Int
    let range: NSRange
}

/// One live document, shared by native commands, inspectors and export.
@MainActor @Observable
final class ScreenplayStudioSession {
    let project: StoryProject
    let workspace: ScreenplayWorkspaceState
    let modelContext: ModelContext
    let editor: FountainEditorController
    @ObservationIgnored weak var planningController: ScreenplayPlanningController?
    var panel: StudioPanelRequest?
    var errorMessage = ""
    var showsError = false
    var navigatorVisible = false
    var navigatorTab = "scenes"
    var selectedTextRevision = 0
    private static let automaticBackupInterval: TimeInterval = 600
    private static let automaticBackupLimit = 40
    @ObservationIgnored private var lastAutomaticBackup = Date.distantPast
    @ObservationIgnored private var lastAutomaticBackupText: String?

    init(project: StoryProject, workspace: ScreenplayWorkspaceState,
         modelContext: ModelContext, editor: FountainEditorController) {
        self.project = project
        self.workspace = workspace
        self.modelContext = modelContext
        self.editor = editor
    }

    var isCurrentDocument: Bool { workspace.projectID == project.currentDocumentID }
    var text: String {
        isCurrentDocument ? project.screenplayText
            : (project.episodes.first { $0.id == workspace.projectID }?.bodyText ?? "")
    }
    var selection: NSRange { editor.selectedRange }
    var selectedText: String {
        let value = text as NSString
        let range = selection
        guard range.location <= value.length else { return "" }
        return value.substring(with: NSRange(location: range.location,
                                            length: min(range.length, value.length - range.location)))
    }
    var pages: [ScreenplayPageSlice] { editor.pageSlices }
    var paragraphAssignments: [ScreenplayParagraphElementAssignment] {
        workspace.documentElementAssignments
    }

    func open(_ panelID: String) { guard isCurrentDocument else { return }; _ = editor.flushEditing(); panel = StudioPanelRequest(id: panelID) }
    func closePanel() { panel = nil }
    func report(_ error: Error) { errorMessage = error.localizedDescription; showsError = true }
    func save() {
        guard isCurrentDocument else { return }
        project.touch()
        workspace.updatedAt = .now
        backupIfDue()
        do { try ProjectPersistenceStore.savePendingChanges(in: modelContext) }
        catch { report(error) }
    }

    /// 自动备份：正文有改动，且离上一次备份已超过十分钟，才在保存时记一个版本快照。
    /// 只保留最近的若干份自动备份，手动存的版本快照不受影响。
    private func backupIfDue() {
        guard Date.now.timeIntervalSince(lastAutomaticBackup) >= Self.automaticBackupInterval else { return }
        let value = project.screenplayText
        guard !value.isEmpty, value != lastAutomaticBackupText else { return }
        // 先记下时间，删除旧版本时会再次调用 save()，这里要挡住递归。
        lastAutomaticBackup = .now
        lastAutomaticBackupText = value
        let stamp = Date.now.formatted(date: .omitted, time: .shortened)
        guard workspace.addRevision(
            title: "自动备份 " + stamp,
            fountainText: value,
            sourceOutline: ScreenplayVersionStore.outlineSnapshot(project),
            adoptedScenesData: project.currentEpisode?.adoptedScenesData,
            parentID: project.currentEpisode?.activeRevisionID
        ) else { return }
        // 版本列表按新到旧排列，跳过最近的几份，其余的自动备份删掉。
        let automatic = workspace.revisions.filter { $0.title.hasPrefix("自动备份") }
        for old in automatic.dropFirst(Self.automaticBackupLimit) {
            try? ScreenplayVersionStore.delete(old.id, in: self)
        }
    }
    @discardableResult
    func checkpoint(_ title: String) -> Bool {
        guard isCurrentDocument else { return false }
        _ = editor.flushEditing()
        guard workspace.addRevision(title: title, fountainText: text, sourceOutline: ScreenplayVersionStore.outlineSnapshot(project), templateID: nil,
                                    adoptedScenesData: project.currentEpisode?.adoptedScenesData,
                                    parentID: project.currentEpisode?.activeRevisionID) else {
            report(NSError(domain: "ScreenplayVersionStore", code: 1, userInfo: [NSLocalizedDescriptionKey: workspace.lastVersionError ?? "版本快照保存失败"]))
            return false
        }
        if let revision = workspace.revisions.first, revision.fountainText == text {
            project.currentEpisode?.activeRevisionID = revision.id
        }
        save()
        return true
    }
    func select(_ range: NSRange) {
        editor.selectRange(range)
        selectedTextRevision += 1
    }
    func replaceSelection(with replacement: String, title: String) {
        replace(range: selection, with: replacement, title: title)
    }
    @discardableResult
    func replace(range: NSRange, with replacement: String, title: String) -> Bool {
        guard checkpoint(title) else { return false }
        editor.replaceRange(range, with: replacement)
        _ = editor.flushEditing()
        save()
        return true
    }
    func replaceDocument(with value: String, title: String,
                         assignments: [ScreenplayParagraphElementAssignment]? = nil) {
        guard checkpoint(title) else { return }
        let length = (text as NSString).length
        editor.replaceRange(NSRange(location: 0, length: length), with: value)
        _ = editor.flushEditing()
        if let assignments { workspace.documentElementAssignments = assignments }
        save()
    }
    func addBookmark() {
        _ = editor.flushEditing()
        let paragraphs = FountainParser.paragraphs(in: text)
        let paragraph = paragraphs.first { NSLocationInRange(selection.location, $0.utf16Range) }
        let title = selectedText.isEmpty ? paragraph?.trimmedText ?? "书签" : selectedText
        var options = documentOptions
        options.bookmarks.append(ScreenplayBookmark(name: String(title.prefix(32)), location: selection.location))
        documentOptions = options
    }

    func didEdit(oldText: String, newText: String, userInitiated: Bool) {
        guard isCurrentDocument, oldText != newText else { return }
        let old = oldText as NSString, new = newText as NSString
        var prefix = 0
        while prefix < old.length && prefix < new.length && old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < old.length - prefix && suffix < new.length - prefix && old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let oldEnd = old.length - suffix
        let delta = new.length - old.length
        var options = documentOptions
        var optionsChanged = false
        if !options.bookmarks.isEmpty {
            for index in options.bookmarks.indices {
                let at = options.bookmarks[index].location
                let updated: Int
                if at >= oldEnd && at > prefix { updated = max(0, at + delta) }
                else if at > prefix { updated = prefix }
                else { continue }
                guard updated != at else { continue }
                options.bookmarks[index].location = updated
                optionsChanged = true
            }
        }
        // 颜色标记跟着正文偏移，和书签一样；删掉整段文字的标记随之消失。
        let production = productionOptions
        if !production.colorMarks.isEmpty {
            func shifted(_ at: Int) -> Int {
                if at >= oldEnd && at > prefix { return max(0, at + delta) }
                if at > prefix { return prefix }
                return at
            }
            var updated = production
            updated.colorMarks = production.colorMarks.compactMap { mark in
                let start = shifted(mark.range.location)
                let end = shifted(mark.range.location + mark.range.length)
                guard end > start else { return nil }
                var copy = mark
                copy.range = ProductionTextRange(NSRange(location: start, length: end - start))
                return copy
            }
            if updated != production, let data = try? JSONEncoder().encode(updated) {
                workspace.productionOptionsData = data
            }
        }
        // SmartType reads cue names and locations from the paper itself.
        // Learning them here wrote the document options on every keystroke
        // and stored half-typed names ("张" on the way to "张三").
        if optionsChanged, let encoded = try? JSONEncoder().encode(options), encoded != workspace.documentOptionsData {
            workspace.documentOptionsData = encoded
        }
    }

}

private struct StudioSessionKey: FocusedValueKey { typealias Value = ScreenplayStudioSession }
extension FocusedValues {
    var studioSession: ScreenplayStudioSession? {
        get { self[StudioSessionKey.self] }
        set { self[StudioSessionKey.self] = newValue }
    }
}
