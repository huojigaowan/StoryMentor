import Foundation
import SwiftData

/// The 文库's records and the operations on them. The library keeps its own
/// store file beside the screenplay store: one container, two
/// configurations, so the screenplay store keeps exactly the schema older
/// versions of the app open.
@MainActor
enum LibraryStore {
    static let screenplayTypes: [any PersistentModel.Type] = [
        StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
    ]
    static let libraryTypes: [any PersistentModel.Type] = [LibraryGroup.self, LibrarySheet.self, LibraryAttachment.self]

    /// Set when the library store would not open and the app runs on the
    /// screenplay store alone; the 文库 then says so and writes nothing.
    static var openProblem: String?
    static var screenplayOpenProblem: String?

    /// Where SwiftData has always kept the screenplay projects.
    static func screenplayStoreURL(in directory: URL = ApplicationDataLocation.currentRoot) -> URL {
        directory.appending(path: "default.store")
    }

    static func libraryStoreURL(in directory: URL = ApplicationDataLocation.currentRoot) -> URL {
        directory.appending(path: "library.store")
    }

    /// The app's container. `directory` is the application support folder;
    /// tests pass a temporary one. `inMemory` keeps both stores in memory.
    static func makeContainer(inMemory: Bool, directory: URL = ApplicationDataLocation.currentRoot) throws -> ModelContainer {
        let screenplaySchema = Schema(screenplayTypes)
        let librarySchema = Schema(libraryTypes)
        let screenplay: ModelConfiguration
        let library: ModelConfiguration
        if inMemory {
            screenplay = ModelConfiguration("default", schema: screenplaySchema, isStoredInMemoryOnly: true)
            library = ModelConfiguration("library", schema: librarySchema, isStoredInMemoryOnly: true)
        } else {
            screenplay = ModelConfiguration("default", schema: screenplaySchema, url: screenplayStoreURL(in: directory))
            library = ModelConfiguration("library", schema: librarySchema, url: libraryStoreURL(in: directory))
        }
        return try ModelContainer(for: Schema(screenplayTypes + libraryTypes), configurations: [screenplay, library])
    }

    /// The app's container. When the library store will not open, the
    /// screenplay store still does, with the library kept in memory and
    /// `openProblem` set so nothing is written to it.
    static func appContainer(inMemory: Bool) -> ModelContainer {
        do {
            if !inMemory { try ApplicationDataLocation.prepareForLaunch() }
            return try makeContainer(inMemory: inMemory)
        } catch {
            openProblem = error.localizedDescription
            let screenplay = ModelConfiguration("default", schema: Schema(screenplayTypes),
                                                url: screenplayStoreURL(), allowsSave: true)
            let library = ModelConfiguration("library", schema: Schema(libraryTypes), isStoredInMemoryOnly: true)
            do {
                try ApplicationDataLocation.validate(ApplicationDataLocation.sessionGeneration)
                return try ModelContainer(for: Schema(screenplayTypes + libraryTypes),
                                          configurations: [screenplay, library])
            } catch {
                screenplayOpenProblem = "本机数据库无法打开：\(error.localizedDescription)。原文件已保留，可在这里从备份恢复。"
                do { return try makeContainer(inMemory: true) }
                catch { fatalError("无法建立恢复界面：\(error.localizedDescription)") }
            }
        }
    }

    // MARK: Fetching

    static func groups(in context: ModelContext) -> [LibraryGroup] {
        (try? context.fetch(FetchDescriptor<LibraryGroup>())) ?? []
    }

    static func sheets(in context: ModelContext) -> [LibrarySheet] {
        (try? context.fetch(FetchDescriptor<LibrarySheet>())) ?? []
    }

    static func group(_ id: UUID, in context: ModelContext) -> LibraryGroup? {
        let descriptor = FetchDescriptor<LibraryGroup>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    static func sheet(_ id: UUID, in context: ModelContext) -> LibrarySheet? {
        let descriptor = FetchDescriptor<LibrarySheet>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    /// Top-level groups of one kind, in sidebar order.
    static func roots(_ kinds: Set<LibraryGroupKind>, in context: ModelContext) -> [LibraryGroup] {
        groups(in: context)
            .filter { $0.parent == nil && kinds.contains($0.kind) && !$0.isTrashed }
            .sorted(by: LibraryOrdering.groups)
    }

    /// 收件箱, made on first use.
    @discardableResult
    static func inbox(in context: ModelContext) -> LibraryGroup {
        if let existing = groups(in: context).first(where: { $0.kind == .inbox && $0.parent == nil }) {
            return existing
        }
        let inbox = LibraryGroup(title: "收件箱", kind: .inbox, ordinal: 0)
        context.insert(inbox)
        return inbox
    }

    /// 拉片, made on first use: always there, never in the trash or inside another group.
    @discardableResult
    static func filmStudies(in context: ModelContext) -> LibraryGroup {
        if let existing = groups(in: context).first(where: { $0.kind == .filmStudy && $0.parent == nil }) {
            if existing.isTrashed { existing.trashedAt = nil }
            return existing
        }
        let group = LibraryGroup(title: "拉片", kind: .filmStudy, ordinal: 0)
        context.insert(group)
        return group
    }

    /// Fixed rows keep their name and place: 收件箱 and 拉片.
    static func isFixed(_ group: LibraryGroup) -> Bool {
        group.kind == .inbox || group.kind == .filmStudy
    }

    /// Sheets kept under 笔记 (收件箱 and note groups), trash excluded.
    static func noteSheets(in context: ModelContext) -> [LibrarySheet] {
        noteSheets(among: sheets(in: context))
    }

    /// The same, among sheets already at hand: a view's query is not
    /// fetched again, which would read every sheet's text once more.
    static func noteSheets(among sheets: [LibrarySheet]) -> [LibrarySheet] {
        sheets.filter { sheet in
            guard !sheet.isTrashed, let group = sheet.group, !isInTrash(group) else { return false }
            let root = group.root.kind
            return root == .inbox || root == .notes
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// The group, or a group above it, is in the trash.
    static func isInTrash(_ group: LibraryGroup) -> Bool {
        var node: LibraryGroup? = group
        while let current = node {
            if current.isTrashed { return true }
            node = current.parent
        }
        return false
    }

    static func isInTrash(_ sheet: LibrarySheet) -> Bool {
        sheet.isTrashed || (sheet.group.map(isInTrash) ?? false)
    }

    // MARK: Screenplay rows

    /// Gives every screenplay project a row under 项目 and drops rows whose
    /// project is gone. Returns whether anything changed.
    @discardableResult
    static func syncScreenplayRows(projects: [StoryProject], in context: ModelContext) -> Bool {
        let rows = groups(in: context).filter { $0.kind == .screenplay }
        let projectIDs = Set(projects.map(\.id))
        var changed = false
        for row in rows where row.screenplayProjectID.map({ !projectIDs.contains($0) }) ?? true {
            context.delete(row)
            changed = true
        }
        let known = Set(rows.compactMap(\.screenplayProjectID))
        var next = nextProjectOrdinal(in: context)
        // Oldest first, so a first sync lists them as they were made.
        for project in projects.sorted(by: { $0.createdAt < $1.createdAt }) where !known.contains(project.id) {
            let row = LibraryGroup(title: project.title, kind: .screenplay, ordinal: next,
                                   screenplayProjectID: project.id, createdAt: project.createdAt)
            context.insert(row)
            next += 1
            changed = true
        }
        for row in rows {
            if let id = row.screenplayProjectID, let project = projects.first(where: { $0.id == id }),
               row.title != project.title {
                row.title = project.title
                changed = true
            }
        }
        return changed
    }

    private static func nextProjectOrdinal(in context: ModelContext) -> Int {
        (groups(in: context).filter { $0.parent == nil && $0.kind.isProject }.map(\.ordinal).max() ?? -1) + 1
    }

    /// A screenplay row is a projection: rename its source as well so the next
    /// sync and the screenplay workspace keep the author's new name.
    @discardableResult
    static func rename(_ group: LibraryGroup, to title: String, in context: ModelContext) throws -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isFixed(group), !group.isDeleted else { return false }
        if group.kind == .screenplay {
            guard let id = group.screenplayProjectID else { return false }
            let descriptor = FetchDescriptor<StoryProject>(predicate: #Predicate { $0.id == id })
            guard let project = try context.fetch(descriptor).first else { return false }
            project.title = name
            project.touch()
        }
        group.title = name
        group.touch()
        return true
    }

    // MARK: Creating

    /// A new sheet at the end of `group` (or right after `after`). An empty
    /// sheet in 拉片 starts as a blank film.
    @discardableResult
    static func createSheet(in group: LibraryGroup, text: String = "", after: LibrarySheet? = nil,
                            isMaterial: Bool = false, in context: ModelContext) -> LibrarySheet {
        let text = text.isEmpty && group.root.kind == .filmStudy ? FilmStudyMarkdown.template : text
        let siblings = group.orderedSheetsByOrdinal
        let ordinal: Int
        if let after, let index = siblings.firstIndex(where: { $0.id == after.id }) {
            ordinal = after.ordinal + 1
            for sibling in siblings[(index + 1)...] { sibling.ordinal += 1 }
        } else {
            ordinal = (siblings.map(\.ordinal).max() ?? -1) + 1
        }
        let sheet = LibrarySheet(text: text, ordinal: ordinal, isMaterial: isMaterial)
        context.insert(sheet)
        sheet.group = group
        group.touch()
        return sheet
    }

    @discardableResult
    static func createGroup(title: String, in parent: LibraryGroup?, kind: LibraryGroupKind = .group,
                            tint: LibraryTint = .standard, symbolName: String = "", isMaterial: Bool = false,
                            in context: ModelContext) -> LibraryGroup {
        let siblings: [LibraryGroup]
        if let parent {
            siblings = parent.children.filter { !$0.isTrashed }
        } else {
            siblings = groups(in: context).filter { $0.parent == nil && sameSection($0.kind, kind) }
        }
        let group = LibraryGroup(title: title, kind: parent == nil ? kind : .group,
                                 ordinal: (siblings.map(\.ordinal).max() ?? 0) + 1,
                                 tint: tint, symbolName: symbolName, isMaterial: isMaterial)
        context.insert(group)
        group.parent = parent
        parent?.touch()
        return group
    }

    private static func sameSection(_ lhs: LibraryGroupKind, _ rhs: LibraryGroupKind) -> Bool {
        lhs.isProject == rhs.isProject
    }

    /// A long-form project: an empty manuscript (内容) and nothing under 其他.
    @discardableResult
    static func createProject(title: String, tint: LibraryTint = .standard, symbolName: String = "",
                              goal: WritingGoal? = nil, deadline: Date? = nil, in context: ModelContext) -> LibraryGroup {
        let project = LibraryGroup(title: title, kind: .project, ordinal: nextProjectOrdinal(in: context),
                                   tint: tint, symbolName: symbolName)
        context.insert(project)
        project.goal = goal
        project.deadline = deadline
        return project
    }

    // MARK: Ordering and moving

    /// Moves sheets into `group` before the sheet at `index` of its manual order.
    static func move(_ sheets: [LibrarySheet], to group: LibraryGroup, at index: Int? = nil) {
        let moving = Set(sheets.map(\.id))
        var order = group.orderedSheetsByOrdinal.filter { !moving.contains($0.id) }
        let position = min(max(0, index ?? order.count), order.count)
        order.insert(contentsOf: sheets, at: position)
        for (offset, sheet) in order.enumerated() {
            if sheet.group?.id != group.id {
                sheet.group?.touch()
                sheet.group = group
            }
            if sheet.ordinal != offset { sheet.ordinal = offset }
        }
        group.touch()
    }

    /// Moves a group under `parent` (nil: the top of its section) at `index`.
    /// 收件箱 and 拉片 stay where they are (拉片 holds films, no groups);
    /// projects stay at the top of 项目; a filter moves among filters.
    static func move(_ group: LibraryGroup, to parent: LibraryGroup?, at index: Int? = nil, in context: ModelContext) {
        guard !isFixed(group), !(group.kind.isProject && parent != nil),
              parent?.kind != .filter, parent?.kind != .screenplay, parent?.root.kind != .filmStudy else { return }
        // A group never goes inside itself.
        var node = parent
        while let current = node {
            if current.id == group.id { return }
            node = current.parent
        }
        let siblings: [LibraryGroup]
        if group.kind == .filter {
            siblings = parent?.orderedFilters ?? roots([.filter], in: context)
        } else if let parent {
            siblings = parent.orderedChildren
        } else if group.kind.isProject {
            siblings = roots([.project, .screenplay], in: context)
        } else {
            siblings = roots([.notes], in: context)
        }
        var order = siblings.filter { $0.id != group.id }
        let position = min(max(0, index ?? order.count), order.count)
        order.insert(group, at: position)
        if group.parent?.id != parent?.id {
            group.parent?.touch()
            group.parent = parent
            if parent != nil, group.kind == .notes { group.kind = .group }
            if parent == nil, group.kind == .group { group.kind = .notes }
            // Outside a project a group is never material.
            if parent == nil || parent?.root.kind != .project { group.isMaterial = false }
        }
        for (offset, item) in order.enumerated() where item.ordinal != offset + 1 { item.ordinal = offset + 1 }
        parent?.touch()
    }

    // MARK: Trash

    static func trash(_ sheets: [LibrarySheet], now: Date = .now) {
        for sheet in sheets {
            sheet.trashedAt = now
            sheet.group?.touch()
        }
    }

    static func trash(_ group: LibraryGroup, now: Date = .now) {
        guard group.kind != .filmStudy else { return }
        group.trashedAt = now
        group.parent?.touch()
    }

    static func restore(_ sheet: LibrarySheet, in context: ModelContext) {
        sheet.trashedAt = nil
        // Its group went to the trash later: the sheet comes back to 收件箱.
        if let group = sheet.group, isInTrash(group) {
            sheet.group = inbox(in: context)
            sheet.ordinal = (sheet.group?.orderedSheetsByOrdinal.map(\.ordinal).max() ?? 0) + 1
        }
        sheet.touch()
    }

    static func restore(_ group: LibraryGroup) {
        group.trashedAt = nil
        group.touch()
    }

    /// What 废纸篓 lists: trashed sheets whose group is not itself in the
    /// trash, and trashed groups whose parent is not.
    static func trashContents(in context: ModelContext) -> (groups: [LibraryGroup], sheets: [LibrarySheet]) {
        let groups = groups(in: context).filter { $0.isTrashed && !($0.parent.map(isInTrash) ?? false) }
        let sheets = sheets(in: context).filter { $0.isTrashed && !($0.group.map(isInTrash) ?? false) }
        return (groups.sorted { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) },
                sheets.sorted { ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast) })
    }

    /// 抹掉: gone for good, with everything inside.
    static func erase(_ sheets: [LibrarySheet], in context: ModelContext) {
        for sheet in sheets { context.delete(sheet) }
    }

    static func erase(_ group: LibraryGroup, in context: ModelContext) {
        context.delete(group)
    }

    static func emptyTrash(in context: ModelContext) {
        let contents = trashContents(in: context)
        contents.sheets.forEach { context.delete($0) }
        contents.groups.forEach { context.delete($0) }
    }

    // MARK: Copies

    @discardableResult
    static func duplicate(_ sheet: LibrarySheet, in context: ModelContext) -> LibrarySheet? {
        guard let group = sheet.group else { return nil }
        // After the whole glue, so the copy does not land inside it.
        let copy = createSheet(in: group, text: sheet.text, after: glued(with: sheet).last ?? sheet,
                               isMaterial: sheet.isMaterial, in: context)
        copy.keywordsData = sheet.keywordsData
        copy.notesData = sheet.notesData
        copy.graphTintRaw = sheet.graphTintRaw
        copy.goalData = sheet.goalData
        copy.writingFormRaw = sheet.writingFormRaw
        // A copy is a new identity, so it must not claim the original's historical titles.
        copyAttachments(of: sheet, to: copy, in: context)
        return copy
    }

    @discardableResult
    static func duplicate(_ group: LibraryGroup, under parent: LibraryGroup? = nil, in context: ModelContext) -> LibraryGroup {
        let target = parent ?? group.parent
        let copy = LibraryGroup(title: parent == nil ? "\(group.title) 副本" : group.title, kind: group.kind,
                                ordinal: group.ordinal + 1, tint: group.tint, symbolName: group.symbolName,
                                isMaterial: group.isMaterial)
        context.insert(copy)
        copy.parent = target
        copy.goalData = group.goalData
        copy.sortRaw = group.sortRaw
        // Glued sheets stay glued to each other in the copy.
        var glues: [UUID: UUID] = [:]
        for sheet in group.orderedSheetsByOrdinal where !sheet.isTrashed {
            let duplicate = LibrarySheet(text: sheet.text, ordinal: sheet.ordinal, isMaterial: sheet.isMaterial)
            context.insert(duplicate)
            duplicate.group = copy
            duplicate.keywordsData = sheet.keywordsData
            duplicate.notesData = sheet.notesData
            duplicate.graphTintRaw = sheet.graphTintRaw
            duplicate.goalData = sheet.goalData
            duplicate.writingFormRaw = sheet.writingFormRaw
            if let glue = sheet.glueID {
                duplicate.glueID = glues[glue] ?? UUID()
                glues[glue] = duplicate.glueID
            }
            copyAttachments(of: sheet, to: duplicate, in: context)
        }
        for child in group.orderedChildren { duplicate(child, under: copy, in: context) }
        for filter in group.orderedFilters {
            let duplicate = LibraryGroup(title: filter.title, kind: .filter, ordinal: filter.ordinal, tint: filter.tint,
                                         symbolName: filter.symbolName)
            context.insert(duplicate)
            duplicate.parent = copy
            duplicate.filterData = filter.filterData
        }
        return copy
    }

    // MARK: 接合, 合并 and 分断

    /// The sheets glued to `sheet`, itself included, in their group's order.
    static func glued(with sheet: LibrarySheet) -> [LibrarySheet] {
        guard let glue = sheet.glueID, let group = sheet.group else { return [sheet] }
        let members = group.orderedSheetsByOrdinal.filter { $0.glueID == glue }
        return members.contains(where: { $0.id == sheet.id }) ? members : [sheet]
    }

    /// Each sheet with the sheets glued to it, in reading order, once each:
    /// what the editor opens for a choice in the list.
    static func expandingGlue(_ sheets: [LibrarySheet]) -> [LibrarySheet] {
        var seen = Set<UUID>()
        var result: [LibrarySheet] = []
        for sheet in sheets {
            for member in glued(with: sheet) where seen.insert(member.id).inserted { result.append(member) }
        }
        return result
    }

    /// 接合文稿: the sheets read as one in the list and the editor, one
    /// after another where the first stands; each stays its own sheet.
    /// They must share a group. Returns whether they were glued.
    @discardableResult
    static func glue(_ sheets: [LibrarySheet]) -> Bool {
        let live = expandingGlue(sheets.filter { !isInTrash($0) })
        // One film, one sheet: films are never read as one.
        guard live.count > 1, let group = live.first?.group,
              live.allSatisfy({ $0.group?.id == group.id && !$0.isFilmStudy }) else { return false }
        let order = group.orderedSheetsByOrdinal
        let ids = Set(live.map(\.id))
        let members = order.filter { ids.contains($0.id) }
        guard let first = order.firstIndex(where: { ids.contains($0.id) }) else { return false }
        var arranged = order.filter { !ids.contains($0.id) }
        arranged.insert(contentsOf: members, at: min(first, arranged.count))
        for (offset, sheet) in arranged.enumerated() where sheet.ordinal != offset { sheet.ordinal = offset }
        let glue = UUID()
        for sheet in members { sheet.glueID = glue }
        group.touch()
        return true
    }

    /// 取消接合: each sheet stands alone again.
    static func unglue(_ sheets: [LibrarySheet]) {
        for sheet in expandingGlue(sheets) { sheet.glueID = nil }
        sheets.first?.group?.touch()
    }

    /// 合并文稿: one new sheet with the sheets' text one after another, where
    /// the first of them stood. The sheets go to the trash; their keywords,
    /// notes and attachments come along.
    @discardableResult
    static func merge(_ sheets: [LibrarySheet], in context: ModelContext) -> LibrarySheet? {
        let live = sheets.filter { !isInTrash($0) }
        guard live.count > 1, !live.contains(where: { $0.isFilmStudy }),
              let first = live.first, let group = first.group else { return nil }
        let text = live.map { $0.text.trimmingCharacters(in: .newlines) }.joined(separator: "\n\n")
        let anchor = live.filter { $0.group?.id == group.id }.min { $0.ordinal < $1.ordinal } ?? first
        let merged = createSheet(in: group, text: text, after: anchor, isMaterial: live.allSatisfy(\.isMaterial),
                                 in: context)
        merged.keywords = live.flatMap(\.keywords)
        merged.notes = live.flatMap(\.notes)
        merged.isFavorite = live.contains(where: \.isFavorite)
        for sheet in live {
            for attachment in sheet.attachments { attachment.sheet = merged }
            sheet.glueID = nil
        }
        trash(live)
        return merged
    }

    /// 选择时分断: the text from the caret on becomes a new sheet right
    /// after this one; a selection becomes a sheet of its own between the
    /// two. Pieces holding nothing are not made. Returns the new sheets.
    @discardableResult
    static func split(_ sheet: LibrarySheet, at range: NSRange, in context: ModelContext) -> [LibrarySheet] {
        guard let group = sheet.group else { return [] }
        let text = sheet.text as NSString
        let start = min(max(0, range.location), text.length)
        let end = min(text.length, start + max(0, range.length))
        var pieces = [text.substring(to: start)]
        if end > start { pieces.append(text.substring(with: NSRange(location: start, length: end - start))) }
        pieces.append(text.substring(from: end))
        let kept = pieces.map { $0.trimmingCharacters(in: .newlines) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard kept.count > 1 else { return [] }
        sheet.setText(kept[0])
        var made: [LibrarySheet] = []
        var after = sheet
        for piece in kept.dropFirst() {
            let next = createSheet(in: group, text: piece, after: after, isMaterial: sheet.isMaterial, in: context)
            next.glueID = sheet.glueID
            adoptAttachments(referencedIn: piece, by: next, in: context)
            made.append(next)
            after = next
        }
        return made
    }

    // MARK: Links and keywords

    /// A long-form project may explicitly share research with a screenplay. The
    /// existing optional identity field is already backed up; the caller owns saving.
    static func associateScreenplay(_ group: LibraryGroup, with projectID: UUID?, in context: ModelContext) throws {
        guard group.kind == .project, group.parent == nil, !isInTrash(group) else {
            throw WorkbenchError.message("只有文库中的顶层写作项目可以关联剧本。")
        }
        if let id = projectID {
            let descriptor = FetchDescriptor<StoryProject>(predicate: #Predicate { $0.id == id })
            guard try context.fetch(descriptor).first != nil else {
                throw WorkbenchError.message("要关联的剧本已经不在工作区中。")
            }
        }
        group.screenplayProjectID = projectID
        group.touch()
    }

    /// The sheet a `[[标题]]` points at: same project first, then anywhere.
    static func sheet(titled title: String, near origin: LibrarySheet?, in context: ModelContext) -> LibrarySheet? {
        sheet(titled: title, near: origin, among: sheets(in: context))
    }

    static func sheet(titled title: String, near origin: LibrarySheet?, among sheets: [LibrarySheet]) -> LibrarySheet? {
        linkCandidates(title, near: origin, among: sheets).first
    }

    /// The UI asks the author when more than one equally local document matches.
    /// Stable addresses never fall back to a title, including when their document was deleted.
    static func linkCandidates(_ raw: String, near origin: LibrarySheet?, among sheets: [LibrarySheet]) -> [LibrarySheet] {
        let target = LibraryDocumentLink(raw)
        let live = sheets.filter { !isInTrash($0) }
        if let reference = target.reference {
            guard reference.kind == .librarySheet else { return [] }
            return live.filter { $0.id == reference.documentID }
        }
        if target.title.isEmpty { return origin.map { [$0] } ?? [] }
        let wanted = normalizedTitle(target.title)
        let matched = live.filter {
            normalizedTitle($0.title) == wanted || $0.linkAliases.contains { normalizedTitle($0) == wanted }
                || normalizedTitle((UnifiedDocumentCatalog.groupPath($0.group) + [$0.title]).joined(separator: "/")) == wanted
        }.sorted {
            let leftCurrent = normalizedTitle($0.title) == wanted, rightCurrent = normalizedTitle($1.title) == wanted
            if leftCurrent != rightCurrent { return leftCurrent }
            return $0.createdAt < $1.createdAt
        }
        guard let root = origin?.group?.root.id else { return matched }
        let local = matched.filter { $0.group?.root.id == root }
        return local.isEmpty ? matched : local
    }

    /// Live sheets by normalized title, oldest first, for looking up many
    /// `[[链接]]` with one reading of each title.
    static func titleIndex(of sheets: [LibrarySheet]) -> [String: [LibrarySheet]] {
        var index: [String: [LibrarySheet]] = [:]
        for sheet in sheets where !isInTrash(sheet) {
            let path = (UnifiedDocumentCatalog.groupPath(sheet.group) + [sheet.title]).joined(separator: "/")
            for title in Set(([sheet.title, path] + sheet.linkAliases).map(normalizedTitle)) where !title.isEmpty {
                index[title, default: []].append(sheet)
            }
        }
        return Dictionary(uniqueKeysWithValues: index.map { title, entries in
            (title, entries.sorted {
                let left = normalizedTitle($0.title) == title, right = normalizedTitle($1.title) == title
                return left != right ? left : $0.createdAt < $1.createdAt
            })
        })
    }

    nonisolated static func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Live sheets called `title` (normalized), oldest first.
    private static func namesakes(of title: String, in sheets: [LibrarySheet]) -> [LibrarySheet] {
        sheets.filter { !isInTrash($0) && normalizedTitle($0.title) == title }.sorted { $0.createdAt < $1.createdAt }
    }

    /// Of sheets sharing a title, the one in `origin`'s project, else the oldest.
    private static func resolve(_ namesakes: [LibrarySheet], near origin: LibrarySheet?) -> LibrarySheet? {
        guard namesakes.count > 1, let root = origin?.group?.root.id else { return namesakes.first }
        return namesakes.first { $0.group?.root.id == root } ?? namesakes.first
    }

    /// Sheets whose `[[标题]]` leads here (Obsidian's 反向链接). When two sheets
    /// share the title, a link counts for the one it opens.
    static func backlinks(to sheet: LibrarySheet, in context: ModelContext) -> [LibrarySheet] {
        backlinks(to: sheet, among: sheets(in: context))
    }

    static func backlinks(to sheet: LibrarySheet, among all: [LibrarySheet]) -> [LibrarySheet] {
        let titles = titleIndex(of: all)
        let liveByID = Dictionary(all.filter { !isInTrash($0) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func targetID(_ raw: String, from origin: LibrarySheet) -> UUID? {
            let target = LibraryDocumentLink(raw)
            if let reference = target.reference {
                return reference.kind == .librarySheet ? liveByID[reference.documentID]?.id : nil
            }
            guard let candidates = titles[normalizedTitle(target.title)] else { return nil }
            return resolve(candidates, near: origin)?.id
        }
        return all.filter { other in
            guard other.id != sheet.id, !isInTrash(other) else { return false }
            let digest = LibrarySheetDigests.shared.digest(for: other)
            return (digest.sheetLinks + digest.addresses.filter { $0.hasPrefix("storymentor:") }).contains {
                targetID($0, from: other) == sheet.id
            }
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Every keyword in use, from the sheets' 关键字 and their written #标签,
    /// with how many sheets carry it.
    static func keywordCounts(in context: ModelContext) -> [(keyword: String, count: Int)] {
        keywordCounts(among: sheets(in: context))
    }

    static func keywordCounts(among sheets: [LibrarySheet]) -> [(keyword: String, count: Int)] {
        var counts: [String: Int] = [:]
        for sheet in sheets where !isInTrash(sheet) {
            for keyword in Set(sheet.keywords + LibrarySheetDigests.shared.digest(for: sheet).tags) { counts[keyword, default: 0] += 1 }
        }
        return counts.map { ($0.key, $0.value) }.sorted {
            $0.count != $1.count ? $0.count > $1.count : $0.keyword.localizedStandardCompare($1.keyword) == .orderedAscending
        }
    }

    /// A sheet carries the keyword as a 关键字 or as a written #标签.
    static func sheet(_ sheet: LibrarySheet, has keyword: String) -> Bool {
        sheet.keywords.contains(keyword) || LibrarySheetDigests.shared.digest(for: sheet).tags.contains(keyword)
    }

    /// Counts every sheet again, as the chosen 标记 reads it. True when a
    /// count changed.
    @discardableResult
    static func recountAll(in context: ModelContext) -> Bool {
        var changed = false
        for sheet in sheets(in: context) {
            let before = sheet.statistics
            sheet.refreshCounts()
            if sheet.statistics != before { changed = true }
        }
        return changed
    }

    // MARK: Saving

    /// Saves without rolling back on failure: the changes stay pending and
    /// the next save tries again, so nothing the author typed is dropped.
    static func save(_ context: ModelContext) throws {
        guard context.hasChanges else { return }
        try context.save()
    }
}

extension LibraryGroup {
    /// Sheets by their manual position, whatever order the list shows.
    var orderedSheetsByOrdinal: [LibrarySheet] {
        sheets.filter { !$0.isTrashed }.sorted {
            $0.ordinal != $1.ordinal ? $0.ordinal < $1.ordinal : $0.createdAt < $1.createdAt
        }
    }
}
