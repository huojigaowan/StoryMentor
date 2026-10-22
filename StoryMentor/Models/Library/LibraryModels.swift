import Foundation
import SwiftData

/// A container in the 文库: the 收件箱, a group of notes, a long-form project,
/// the library row of a screenplay project, or a group inside any of them.
/// Library records live in their own store file (`LibraryStore.storeURL`),
/// so the screenplay store keeps exactly the schema it had.
@Model
final class LibraryGroup {
    @Attribute(.unique) var id: UUID
    var title: String
    var kindRaw: String
    var ordinal: Int
    var tintRaw: String
    /// An SF Symbol; empty means the kind's own icon.
    var symbolName: String
    /// Inside a project: listed under “其他”, outside the manuscript. Its
    /// sheets count neither toward the project's goal nor its export.
    var isMaterial: Bool
    var goalData: Data
    var sortRaw: String
    /// For a `.screenplay` row: the screenplay project it opens.
    var screenplayProjectID: UUID?
    var deadline: Date?
    var trashedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var parent: LibraryGroup?
    /// For a `.filter` (智能过滤器): its conditions, as `LibraryFilter`.
    /// Added after the first release; older stores open with it empty.
    var filterData: Data?

    @Relationship(deleteRule: .cascade, inverse: \LibraryGroup.parent)
    var children: [LibraryGroup] = []

    @Relationship(deleteRule: .cascade, inverse: \LibrarySheet.group)
    var sheets: [LibrarySheet] = []

    init(id: UUID = UUID(), title: String, kind: LibraryGroupKind, ordinal: Int = 0,
         tint: LibraryTint = .standard, symbolName: String = "", isMaterial: Bool = false,
         screenplayProjectID: UUID? = nil, createdAt: Date = .now) {
        self.id = id
        self.title = title
        self.kindRaw = kind.rawValue
        self.ordinal = ordinal
        self.tintRaw = tint.rawValue
        self.symbolName = symbolName
        self.isMaterial = isMaterial
        self.goalData = Data()
        self.sortRaw = LibrarySortOrder.manual.rawValue
        self.screenplayProjectID = screenplayProjectID
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}

/// One piece of writing: a note, a chapter, a scene. The text is Markdown in
/// the 剧本工作室 dialect (`MarkdownXL`); its first line is its title.
@Model
final class LibrarySheet {
    @Attribute(.unique) var id: UUID
    var text: String
    var ordinal: Int
    var keywordsData: Data
    var notesData: Data
    var goalData: Data
    var isFavorite: Bool
    var isMaterial: Bool
    /// Counted after typing pauses, so lists, goals and project totals
    /// need not read every sheet's text.
    var characterCount: Int
    var characterNoSpaceCount: Int
    var wordCount: Int
    var sentenceCount: Int
    var paragraphCount: Int
    var lineCount: Int
    var trashedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var group: LibraryGroup?
    /// Sheets sharing a glue are one piece in the list and the editor
    /// (接合文稿), while each stays its own sheet. Added after the first release.
    var glueID: UUID?
    /// nil follows the graph's automatic/project color; optional for older stores.
    var graphTintRaw: String?
    /// Historical first-line titles keep existing readable [[links]] working after a rename.
    /// Optional fields allow existing libraries to migrate without replacing their text.
    var linkAliasesData: Data?
    var writingFormRaw: String?

    /// Images and files kept with the sheet (附件); inline images point at them.
    @Relationship(deleteRule: .cascade, inverse: \LibraryAttachment.sheet)
    var attachments: [LibraryAttachment] = []

    init(id: UUID = UUID(), text: String = "", ordinal: Int = 0, isMaterial: Bool = false,
         createdAt: Date = .now) {
        self.id = id
        self.text = text
        self.ordinal = ordinal
        self.keywordsData = Data()
        self.notesData = Data()
        self.goalData = Data()
        self.isFavorite = false
        self.isMaterial = isMaterial
        self.characterCount = 0
        self.characterNoSpaceCount = 0
        self.wordCount = 0
        self.sentenceCount = 0
        self.paragraphCount = 0
        self.lineCount = 0
        self.createdAt = createdAt
        self.updatedAt = createdAt
        refreshCounts()
    }
}

/// An image or a file kept with a sheet (Ulysses' 附件). The bytes live
/// beside the store, not in it. An inline image in the text points here as
/// `![说明](attachment:ID)`.
@Model
final class LibraryAttachment {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var fileName: String
    /// The uniform type, “public.png” and the like.
    var typeIdentifier: String
    @Attribute(.externalStorage) var data: Data
    var caption: String
    var createdAt: Date
    var sheet: LibrarySheet?

    init(id: UUID = UUID(), kind: LibraryAttachmentKind, fileName: String, typeIdentifier: String, data: Data,
         caption: String = "", createdAt: Date = .now) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.fileName = fileName
        self.typeIdentifier = typeIdentifier
        self.data = data
        self.caption = caption
        self.createdAt = createdAt
    }
}

nonisolated enum LibraryAttachmentKind: String, Codable, Sendable {
    case image, file
}

extension LibraryAttachment {
    var kind: LibraryAttachmentKind { LibraryAttachmentKind(rawValue: kindRaw) ?? .file }

    /// What an inline image writes as its address.
    var reference: String { LibraryAttachment.scheme + id.uuidString }

    static let scheme = "attachment:"

    /// The attachment an image address points at, if it is one of ours.
    static func id(in address: String) -> UUID? {
        guard address.hasPrefix(scheme) else { return nil }
        return UUID(uuidString: String(address.dropFirst(scheme.count)))
    }
}

extension LibraryGroup {
    var kind: LibraryGroupKind {
        get { LibraryGroupKind(rawValue: kindRaw) ?? .group }
        set { kindRaw = newValue.rawValue }
    }

    var tint: LibraryTint {
        get { LibraryTint(rawValue: tintRaw) ?? .standard }
        set { tintRaw = newValue.rawValue }
    }

    var sortOrder: LibrarySortOrder {
        get { LibrarySortOrder(rawValue: sortRaw) ?? .manual }
        set { sortRaw = newValue.rawValue }
    }

    var goal: WritingGoal? {
        get { PersistentPayloadCodec.decodeOptional(WritingGoal.self, from: goalData, label: "LibraryGroup.goal") }
        set {
            goalData = newValue.map {
                PersistentPayloadCodec.encode($0, preserving: goalData, label: "LibraryGroup.goal")
            } ?? Data()
            touch()
        }
    }

    /// The icon shown in the sidebar.
    var displaySymbol: String {
        symbolName.isEmpty ? kind.defaultSymbol : symbolName
    }

    var isTrashed: Bool { trashedAt != nil }

    /// The top of this group's tree: the inbox, a notes group, a project.
    var root: LibraryGroup {
        var node = self
        while let parent = node.parent { node = parent }
        return node
    }

    /// Material if this group, or any group above it inside its project, is.
    var isWithinMaterial: Bool {
        var node: LibraryGroup? = self
        while let current = node, current.kind == .group {
            if current.isMaterial { return true }
            node = current.parent
        }
        return false
    }

    /// Child groups in sidebar order, trash and filters excluded.
    var orderedChildren: [LibraryGroup] {
        children.filter { !$0.isTrashed && $0.kind != .filter }.sorted(by: LibraryOrdering.groups)
    }

    /// The 智能过滤器 kept in this group, in sidebar order.
    var orderedFilters: [LibraryGroup] {
        children.filter { !$0.isTrashed && $0.kind == .filter }.sorted(by: LibraryOrdering.groups)
    }

    /// Sheets in this group's chosen order, trash excluded.
    var orderedSheets: [LibrarySheet] {
        LibraryOrdering.sheets(sheets.filter { !$0.isTrashed }, by: sortOrder)
    }

    /// This group and every group below it, depth first, trash excluded.
    var subtree: [LibraryGroup] {
        [self] + orderedChildren.flatMap(\.subtree)
    }

    /// Every sheet in this group and below, in reading order.
    var allSheets: [LibrarySheet] {
        subtree.flatMap(\.orderedSheets)
    }

    /// The manuscript of this group: its sheets and its groups' sheets,
    /// material left out unless this group is itself material.
    var manuscriptSheets: [LibrarySheet] {
        let material = isWithinMaterial
        return subtree
            .filter { material || !$0.isWithinMaterial }
            .flatMap(\.orderedSheets)
            .filter { material || !$0.isMaterial }
    }

    /// The counts of the manuscript, from each sheet's cached counts.
    var statistics: TextStatistics {
        manuscriptSheets.reduce(TextStatistics()) { $0 + $1.statistics }
    }

    func touch() { updatedAt = .now }
}

extension LibrarySheet {
    var keywords: [String] {
        get { PersistentPayloadCodec.decode([String].self, from: keywordsData, default: [], label: "LibrarySheet.keywords") }
        set {
            var seen = Set<String>()
            let cleaned = newValue
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
            keywordsData = cleaned.isEmpty ? Data()
                : PersistentPayloadCodec.encode(cleaned, preserving: keywordsData, label: "LibrarySheet.keywords")
            touch()
        }
    }

    var notesAreReadable: Bool {
        notesData.isEmpty || (try? JSONDecoder().decode([LibrarySheetNote].self, from: notesData)) != nil
    }

    var notes: [LibrarySheetNote] {
        get { PersistentPayloadCodec.decode([LibrarySheetNote].self, from: notesData, default: [], label: "LibrarySheet.notes") }
        set {
            guard notesAreReadable else { return }
            notesData = newValue.isEmpty ? Data()
                : PersistentPayloadCodec.encode(newValue, preserving: notesData, label: "LibrarySheet.notes")
            touch()
        }
    }

    var goal: WritingGoal? {
        get { PersistentPayloadCodec.decodeOptional(WritingGoal.self, from: goalData, label: "LibrarySheet.goal") }
        set {
            goalData = newValue.map {
                PersistentPayloadCodec.encode($0, preserving: goalData, label: "LibrarySheet.goal")
            } ?? Data()
            touch()
        }
    }

    var isTrashed: Bool { trashedAt != nil }

    /// The first line without its markup, as the list and 快速打开 show it.
    var title: String { MarkdownXL.title(of: text) }

    var linkAliases: [String] {
        guard let data = linkAliasesData else { return [] }
        return PersistentPayloadCodec.decode([String].self, from: data, default: [], label: "LibrarySheet.linkAliases")
    }

    var graphTint: LibraryTint {
        get { graphTintRaw.flatMap(LibraryTint.init(rawValue:)) ?? .standard }
        set { graphTintRaw = newValue == .standard ? nil : newValue.rawValue }
    }

    /// Material on its own or because its group is.
    var countsAsMaterial: Bool { isMaterial || (group?.isWithinMaterial ?? false) }

    /// Writes new text and its counts. Typing goes through here, so the
    /// cached counts never drift from the text. `statistics`, when given,
    /// must be the counts of `value`.
    func setText(_ value: String, statistics: TextStatistics? = nil) {
        guard !value.isSameText(as: text) else { return }
        replaceText(with: value, statistics: statistics)
    }

    /// `setText` for a caller that has just compared: a long text is not
    /// compared twice.
    func replaceText(with value: String, statistics: TextStatistics? = nil) {
        let previousTitle = title
        let nextTitle = MarkdownXL.title(of: value)
        if !previousTitle.isEmpty, LibraryStore.normalizedTitle(previousTitle) != LibraryStore.normalizedTitle(nextTitle) {
            var aliases = linkAliases
            if !aliases.contains(where: { LibraryStore.normalizedTitle($0) == LibraryStore.normalizedTitle(previousTitle) }) {
                aliases.append(previousTitle)
                linkAliasesData = PersistentPayloadCodec.encode(aliases, preserving: linkAliasesData ?? Data(),
                                                                label: "LibrarySheet.linkAliases")
            }
        }
        text = value
        store(statistics ?? TextStatistics(markdown: value))
        touch()
    }

    func refreshCounts() {
        store(TextStatistics(markdown: text))
    }

    /// Counts that follow the text a moment later: a long sheet is counted
    /// off the main thread.
    func updateCounts(_ counts: TextStatistics) {
        store(counts)
    }

    /// The counts as of the last write.
    var statistics: TextStatistics {
        var counts = TextStatistics()
        counts.characters = characterCount
        counts.charactersExcludingSpaces = characterNoSpaceCount
        counts.words = wordCount
        counts.sentences = sentenceCount
        counts.paragraphs = paragraphCount
        counts.lines = lineCount
        return counts
    }

    private func store(_ counts: TextStatistics) {
        if characterCount != counts.characters { characterCount = counts.characters }
        if characterNoSpaceCount != counts.charactersExcludingSpaces {
            characterNoSpaceCount = counts.charactersExcludingSpaces
        }
        if wordCount != counts.words { wordCount = counts.words }
        if sentenceCount != counts.sentences { sentenceCount = counts.sentences }
        if paragraphCount != counts.paragraphs { paragraphCount = counts.paragraphs }
        if lineCount != counts.lines { lineCount = counts.lines }
    }

    func touch() { updatedAt = .now }
}

extension String {
    /// The same UTF-16 as `other`, as NSString's `isEqual(to:)` decides. Two
    /// native texts are compared by their bytes: a long text's UTF-16 index
    /// (about 12 ms for 1.5 million characters) is not built just for this.
    nonisolated func isSameText(as other: String) -> Bool {
        let byBytes = utf8.withContiguousStorageIfAvailable { mine in
            other.utf8.withContiguousStorageIfAvailable { theirs in
                mine.count == theirs.count && (mine.isEmpty || memcmp(mine.baseAddress, theirs.baseAddress, mine.count) == 0)
            }
        }
        if let same = byBytes ?? nil { return same }
        return (self as NSString).isEqual(to: other)
    }
}

/// A note kept beside a sheet, never in its text (Ulysses' 文稿笔记).
nonisolated struct LibrarySheetNote: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var text: String
    var createdAt = Date.now
}
