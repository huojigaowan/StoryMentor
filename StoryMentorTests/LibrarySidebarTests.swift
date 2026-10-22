import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibrarySidebarTests {
    @Test func screenplayRenameSurvivesSyncAndReopeningBothStores() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sidebar-rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let projectID = UUID()
        var rowID: UUID?
        var folderID: UUID?
        do {
            let container = try LibraryStore.makeContainer(inMemory: false, directory: directory)
            let context = container.mainContext
            let project = StoryProject(id: projectID, title: "旧剧本名")
            project.screenplayText = "第一场\n正文保持原样。"
            context.insert(project)
            LibraryStore.syncScreenplayRows(projects: [project], in: context)
            let row = try #require(LibraryStore.groups(in: context).first { $0.screenplayProjectID == projectID })
            rowID = row.id
            let folder = LibraryStore.createGroup(title: "原文件夹", in: nil, kind: .notes, in: context)
            folderID = folder.id
            LibraryStore.createSheet(in: folder, text: "# 保留的文稿", in: context)

            #expect(try LibraryStore.rename(row, to: "  雨夜来信\n", in: context))
            #expect(try LibraryStore.rename(folder, to: "故事灵感", in: context))
            #expect(!LibraryStore.syncScreenplayRows(projects: [project], in: context))
            try LibraryStore.save(context)
        }
        let reopened = try LibraryStore.makeContainer(inMemory: false, directory: directory)
        let projects = try reopened.mainContext.fetch(FetchDescriptor<StoryProject>())
        let project = try #require(projects.first { $0.id == projectID })
        #expect(project.title == "雨夜来信")
        #expect(project.screenplayText == "第一场\n正文保持原样。")
        let savedRowID = try #require(rowID)
        let savedFolderID = try #require(folderID)
        #expect(LibraryStore.group(savedRowID, in: reopened.mainContext)?.title == "雨夜来信")
        let folder = try #require(LibraryStore.group(savedFolderID, in: reopened.mainContext))
        #expect(folder.title == "故事灵感")
        #expect(folder.orderedSheets.map(\.title) == ["保留的文稿"])
    }

    @Test func blankNamesAndMissingScreenplaysDoNotRenameRows() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let folder = LibraryStore.createGroup(title: "灵感", in: nil, kind: .notes, in: context)
        #expect(try !LibraryStore.rename(folder, to: " \n\t", in: context))
        #expect(folder.title == "灵感")
        let orphan = LibraryGroup(title: "旧项目", kind: .screenplay, screenplayProjectID: UUID())
        context.insert(orphan)
        #expect(try !LibraryStore.rename(orphan, to: "不存在的项目", in: context))
        #expect(orphan.title == "旧项目")
    }

    @Test func legacyInboxSelectionAndSheetsRemainAvailableFromTheQuill() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let inbox = LibraryStore.inbox(in: context)
        let existing = LibraryStore.createSheet(in: inbox, text: "# 原来的文稿", in: context)
        let folder = LibraryStore.createGroup(title: "自己的文件夹", in: nil, kind: .notes, in: context)
        let filed = LibraryStore.createSheet(in: folder, text: "# 已整理", in: context)
        let groups = LibraryStore.groups(in: context)
        let sheets = LibraryStore.sheets(in: context)
        for selection in [LibrarySidebarItem.group(inbox.id), .destination(for: inbox)] {
            let content = LibraryListContent(selection: selection, groups: groups, sheets: sheets,
                                             query: "", scope: .anywhere, keywords: [], in: context)
            #expect(content.showsQuill)
            #expect(Set(content.sections.flatMap(\.sheets).map(\.id)) == [existing.id, filed.id])
        }
        #expect(LibrarySidebarItem.destination(for: inbox) == .allNotes)
        #expect(LibrarySidebarItem.destination(for: folder) == .group(folder.id))
    }
}
