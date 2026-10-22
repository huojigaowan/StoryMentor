import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// The 文库 as the first release (1f3e1cb9) stored it: the same entity
/// names and fields, nothing added since. A store written with these must
/// open in the current version with its contents intact.
enum LibrarySchemaFirstRelease {
    @Model
    final class LibraryGroup {
        @Attribute(.unique) var id: UUID
        var title: String
        var kindRaw: String
        var ordinal: Int
        var tintRaw: String
        var symbolName: String
        var isMaterial: Bool
        var goalData: Data
        var sortRaw: String
        var screenplayProjectID: UUID?
        var deadline: Date?
        var trashedAt: Date?
        var createdAt: Date
        var updatedAt: Date
        var parent: LibraryGroup?

        @Relationship(deleteRule: .cascade, inverse: \LibraryGroup.parent)
        var children: [LibraryGroup] = []

        @Relationship(deleteRule: .cascade, inverse: \LibrarySheet.group)
        var sheets: [LibrarySheet] = []

        init(id: UUID, title: String, kindRaw: String, ordinal: Int, createdAt: Date) {
            self.id = id
            self.title = title
            self.kindRaw = kindRaw
            self.ordinal = ordinal
            self.tintRaw = "standard"
            self.symbolName = ""
            self.isMaterial = false
            self.goalData = Data()
            self.sortRaw = "manual"
            self.createdAt = createdAt
            self.updatedAt = createdAt
        }
    }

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

        init(id: UUID, text: String, ordinal: Int, keywordsData: Data, createdAt: Date) {
            self.id = id
            self.text = text
            self.ordinal = ordinal
            self.keywordsData = keywordsData
            self.notesData = Data()
            self.goalData = Data()
            self.isFavorite = true
            self.isMaterial = false
            self.characterCount = 3
            self.characterNoSpaceCount = 3
            self.wordCount = 3
            self.sentenceCount = 1
            self.paragraphCount = 2
            self.lineCount = 2
            self.createdAt = createdAt
            self.updatedAt = createdAt
        }
    }
}

@MainActor
struct LibraryMigrationTests {
    @Test func aStoreFromTheFirstReleaseOpensWithEverythingInIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "library-upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let groupID = UUID(), sheetID = UUID()
        let made = Date(timeIntervalSince1970: 1_800_000_000)
        do {
            let first = try ModelContainer(for: LibrarySchemaFirstRelease.LibraryGroup.self,
                                           LibrarySchemaFirstRelease.LibrarySheet.self,
                                           configurations: ModelConfiguration(url: LibraryStore.libraryStoreURL(in: folder)))
            let context = first.mainContext
            let group = LibrarySchemaFirstRelease.LibraryGroup(id: groupID, title: "雨夜", kindRaw: "project", ordinal: 1,
                                                               createdAt: made)
            context.insert(group)
            let sheet = LibrarySchemaFirstRelease.LibrarySheet(
                id: sheetID, text: "# 第一章\n\n雨落。", ordinal: 0,
                keywordsData: try JSONEncoder().encode(["线索"]), createdAt: made)
            context.insert(sheet)
            sheet.group = group
            try context.save()
        }

        let container = try LibraryStore.makeContainer(inMemory: false, directory: folder)
        let context = container.mainContext
        let group = try #require(LibraryStore.group(groupID, in: context))
        let sheet = try #require(LibraryStore.sheet(sheetID, in: context))
        #expect(group.kind == .project)
        #expect(group.title == "雨夜")
        #expect(group.filterData == nil)
        #expect(sheet.group?.id == groupID)
        #expect(sheet.title == "第一章")
        #expect(sheet.keywords == ["线索"])
        #expect(sheet.isFavorite)
        #expect(sheet.wordCount == 3)
        #expect(sheet.createdAt == made)
        #expect(sheet.glueID == nil)
        #expect(sheet.graphTintRaw == nil)
        #expect(sheet.graphTint == .standard)
        #expect(sheet.attachments.isEmpty)

        // What came after the first release is written and read back.
        let image = LibraryAttachment(kind: .image, fileName: "封面.png", typeIdentifier: "public.png",
                                      data: Data([0x89, 0x50, 0x4E, 0x47]))
        context.insert(image)
        image.sheet = sheet
        sheet.glueID = UUID()
        try LibraryStore.save(context)
        let reopened = try LibraryStore.makeContainer(inMemory: false, directory: folder)
        let again = try #require(LibraryStore.sheet(sheetID, in: reopened.mainContext))
        #expect(again.attachments.map(\.fileName) == ["封面.png"])
        #expect(again.attachments.first?.data == Data([0x89, 0x50, 0x4E, 0x47]))
        #expect(again.glueID == sheet.glueID)
    }
}
