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
    @discardableResult
    func replace(range: NSRange, with replacement: String, title: String) -> Bool {
        guard checkpoint(title) else { return false }
        editor.replaceRange(range, with: replacement)
        _ = editor.flushEditing()
        save()
        return true
    }
    /// 整篇换成另一份文字，先记一个版本快照。只替换两份文字不同的那一截：
    /// 整篇替换会让每一段都继承第一个字的元素指定。
    @discardableResult
    func replaceDocument(with value: String, title: String,
                         assignments: [ScreenplayParagraphElementAssignment]? = nil) -> Bool {
        guard checkpoint(title) else { return false }
        if let edit = ScreenplayTextReplacement.difference(from: text, to: value) {
            guard editor.replace([edit], actionName: title) else {
                report(WorkbenchError.message("未能替换正文，原稿未更改。"))
                return false
            }
        }
        _ = editor.flushEditing()
        if let assignments { workspace.documentElementAssignments = assignments }
        save()
        return true
    }

    /// 几处替换，先记一个版本快照，然后是一次原生撤销。每一处只换自己那几个字，
    /// 人物行、场景标题上的元素指定留在原处。
    @discardableResult
    func replace(_ edits: [ScreenplayTextReplacement], title: String) -> Bool {
        guard !edits.isEmpty else { return true }
        guard checkpoint(title) else { return false }
        guard editor.replace(edits, actionName: title) else {
            report(WorkbenchError.message("未能替换正文，原稿未更改。"))
            return false
        }
        _ = editor.flushEditing()
        save()
        return true
    }

    /// 角色全局改名：全剧所有分集里这个名字出现的每一处都改。其他分集按各自的元素指定找段落，
    /// 改之前先各记一个版本快照，哪一集记不下就整件不做；当前这一集照常记快照，一次 ⌘Z 撤回。
    /// 返回改了几处；出错时已经告诉作者，返回 nil。
    @discardableResult
    func renameCharacterEverywhere(_ oldName: String, to newName: String) -> Int? {
        renameCharacterEverywhere([oldName], to: newName)
    }

    /// 几种写法（“沈青颜”“沈清晏”）一起改成同一个新名字。
    @discardableResult
    func renameCharacterEverywhere(_ oldNames: [String], to newName: String) -> Int? {
        guard isCurrentDocument, !oldNames.isEmpty else { return nil }
        let title = "角色改名：\(oldNames.joined(separator: "、")) → \(newName)"
        let current = editor.flushEditing() ?? text
        let currentParagraphs = ScreenplayElementResolver.paragraphs(
            in: current, assignments: paragraphAssignments, styles: workspace.elementStyles)
        struct Pending {
            let episode: StoryEpisode
            let state: ScreenplayWorkspaceState
            let text: String
            let assignments: [ScreenplayParagraphElementAssignment]
        }
        var pending: [Pending] = []
        var currentEdits: [ScreenplayTextReplacement] = []
        var count = 0
        do {
            let sources = try otherEpisodeSources()
            // 更长的人物名（改“李明”时的“李明亮”）在哪一集出现过都不拆。
            let speakers = ScreenplayCharacterRenameSurvey.speakers(in: [currentParagraphs] + sources.map(\.paragraphs))
            currentEdits = ScreenplayCharacterRenamer.replacements(
                oldNames, to: newName, in: current, paragraphs: currentParagraphs, protecting: speakers)
            count = currentEdits.count
            for source in sources {
                let renamed = ScreenplayCharacterRenamer.renaming(
                    oldNames, to: newName, in: source.episode.bodyText, paragraphs: source.paragraphs,
                    assignments: source.assignments, styles: source.styles, protecting: speakers)
                guard renamed.count > 0 else { continue }
                let state: ScreenplayWorkspaceState
                if let existing = source.state {
                    state = existing
                } else {
                    // 从没打开过的集：建一份工作区状态，用来存它的版本快照。
                    state = ScreenplayWorkspaceState(projectID: source.episode.id)
                    try ScreenplayProjectFormatStore.configureIfNeeded(state, for: project.projectFormat)
                    modelContext.insert(state)
                }
                pending.append(Pending(episode: source.episode, state: state, text: renamed.text,
                                       assignments: renamed.assignments))
                count += renamed.count
            }
            // 先把每一集改名前的样子记下来；任何一集记不下，哪一集都不改。
            for item in pending {
                guard item.state.addRevision(
                    title: title,
                    fountainText: item.episode.bodyText,
                    sourceOutline: ScreenplayVersionStore.outlineSnapshot(project),
                    adoptedScenesData: item.episode.adoptedScenesData,
                    parentID: item.episode.activeRevisionID
                ) else {
                    throw WorkbenchError.message("第\(item.episode.ordinal)集的版本快照没有记下（\(item.state.lastVersionError ?? "原因不明")），各集都没有改名。")
                }
                if let revision = item.state.revisions.first, revision.fountainText == item.episode.bodyText {
                    item.episode.activeRevisionID = revision.id
                }
            }
        } catch {
            report(error)
            return nil
        }
        guard count > 0 else { return 0 }
        if !currentEdits.isEmpty, !replace(currentEdits, title: title) { return nil }
        guard !pending.isEmpty else { return count }
        for item in pending {
            item.episode.bodyText = item.text
            item.state.documentElementAssignments = item.assignments
        }
        project.touch()
        do {
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
        } catch {
            report(WorkbenchError.message("当前这一集已改名，其他分集的改名没有存上：\(error.localizedDescription)"))
            return nil
        }
        return count
    }

    /// 改名面板用：全剧每一集的文字与段落，当前这一集在前、用编辑器里最新的文字。
    func characterRenameSurvey() -> ScreenplayCharacterRenameSurvey? {
        guard isCurrentDocument else { return nil }
        let current = editor.flushEditing() ?? text
        do {
            var episodes = [ScreenplayCharacterRenameSurvey.Episode(
                isCurrent: true, text: current,
                paragraphs: ScreenplayElementResolver.paragraphs(
                    in: current, assignments: paragraphAssignments, styles: workspace.elementStyles))]
            for source in try otherEpisodeSources() {
                episodes.append(.init(isCurrent: false, text: source.episode.bodyText, paragraphs: source.paragraphs))
            }
            return ScreenplayCharacterRenameSurvey(episodes: episodes)
        } catch {
            report(error)
            return nil
        }
    }

    /// 别的分集，按分集顺序：各自的工作区状态（从没打开过的集没有）、元素指定、样式和解析好的段落。
    private struct EpisodeSource {
        let episode: StoryEpisode
        let state: ScreenplayWorkspaceState?
        let assignments: [ScreenplayParagraphElementAssignment]
        let styles: [ScreenplayElementStyleDefinition]
        let paragraphs: [ScreenplayResolvedParagraph]
    }

    /// Who speaks in the other episodes, in episode order, each episode
    /// read with its own element settings; none when they cannot be read.
    func otherEpisodeSpeakers() -> [String] {
        guard let sources = try? otherEpisodeSources() else { return [] }
        return ScreenplayCharacterRenameSurvey.speakers(in: sources.map(\.paragraphs))
    }

    private func otherEpisodeSources() throws -> [EpisodeSource] {
        let defaults = ScreenplayElementStyleDefinition.defaultStyles(for: project.projectFormat)
        return try project.episodes.sorted(by: { $0.ordinal < $1.ordinal })
            .filter { $0.id != workspace.projectID }
            .map { episode in
                let state = try ProjectPersistenceStore.existingScreenplayState(documentID: episode.id, in: modelContext)
                let saved = state?.elementStyles ?? []
                let styles = saved.isEmpty ? defaults : saved
                let assignments = state?.documentElementAssignments ?? []
                return EpisodeSource(
                    episode: episode, state: state, assignments: assignments, styles: styles,
                    paragraphs: ScreenplayElementResolver.paragraphs(in: episode.bodyText, assignments: assignments,
                                                                     styles: styles))
            }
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
