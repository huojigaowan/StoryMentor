import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibraryStoreTests {
    @Test func libraryStoreOpensBesideAnOlderScreenplayStoreWithoutChangingIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "library-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let screenplayURL = LibraryStore.screenplayStoreURL(in: folder)
        let projectID = UUID()
        // As versions before the 文库 made it: one configuration, the screenplay models.
        do {
            let older = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                           configurations: ModelConfiguration(url: screenplayURL))
            older.mainContext.insert(StoryProject(id: projectID, title: "旧剧本"))
            try older.mainContext.save()
        }
        do {
            let container = try LibraryStore.makeContainer(inMemory: false, directory: folder)
            let context = container.mainContext
            #expect(try context.fetch(FetchDescriptor<StoryProject>()).map(\.id) == [projectID])
            LibraryStore.createSheet(in: LibraryStore.inbox(in: context), text: "# 想法\n\n雨夜。", in: context)
            try LibraryStore.save(context)
        }
        #expect(FileManager.default.fileExists(atPath: LibraryStore.libraryStoreURL(in: folder).path))
        // An older version still opens the screenplay store on its own.
        let reopened = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                          configurations: ModelConfiguration(url: screenplayURL))
        #expect(try reopened.mainContext.fetch(FetchDescriptor<StoryProject>()).map(\.title) == ["旧剧本"])
        // The library's records went to their own file.
        let library = try ModelContainer(for: LibraryGroup.self, LibrarySheet.self,
                                         configurations: ModelConfiguration(url: LibraryStore.libraryStoreURL(in: folder)))
        #expect(try library.mainContext.fetch(FetchDescriptor<LibrarySheet>()).map(\.title) == ["想法"])
    }

    @Test func newSheetsGoAfterTheChosenSheetAndMoveBetweenGroups() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let inbox = LibraryStore.inbox(in: context)
        let first = LibraryStore.createSheet(in: inbox, text: "# 一", in: context)
        let third = LibraryStore.createSheet(in: inbox, text: "# 三", in: context)
        LibraryStore.createSheet(in: inbox, text: "# 二", after: first, in: context)
        #expect(inbox.orderedSheets.map(\.title) == ["一", "二", "三"])
        #expect(LibraryStore.inbox(in: context).id == inbox.id)

        let ideas = LibraryStore.createGroup(title: "灵感", in: nil, kind: .notes, in: context)
        LibraryStore.move([third], to: ideas)
        LibraryStore.move([first], to: ideas, at: 0)
        #expect(ideas.orderedSheets.map(\.title) == ["一", "三"])
        #expect(inbox.orderedSheets.map(\.title) == ["二"])
        #expect(Set(LibraryStore.noteSheets(in: context).map(\.title)) == ["一", "二", "三"])
    }

    @Test func groupsMoveBetweenSectionsButNeverIntoThemselves() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let ideas = LibraryStore.createGroup(title: "灵感", in: nil, kind: .notes, in: context)
        let travel = LibraryStore.createGroup(title: "旅行", in: nil, kind: .notes, in: context)
        LibraryStore.move(travel, to: ideas, in: context)
        #expect(travel.parent?.id == ideas.id)
        #expect(travel.kind == .group)
        LibraryStore.move(ideas, to: travel, in: context)
        #expect(ideas.parent == nil)
        LibraryStore.move(travel, to: nil, at: 0, in: context)
        #expect(travel.parent == nil)
        #expect(travel.kind == .notes)
        #expect(LibraryStore.roots([.notes], in: context).map(\.title) == ["旅行", "灵感"])
        let novel = LibraryStore.createProject(title: "长篇", in: context)
        LibraryStore.move(novel, to: ideas, in: context)
        #expect(novel.parent == nil)
    }

    @Test func trashListsWhatWasThrownAwayAndRestoresIntoTheInbox() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let inbox = LibraryStore.inbox(in: context)
        let ideas = LibraryStore.createGroup(title: "灵感", in: nil, kind: .notes, in: context)
        let loose = LibraryStore.createSheet(in: inbox, text: "# 零散", in: context)
        let kept = LibraryStore.createSheet(in: ideas, text: "# 留着", in: context)
        let early = LibraryStore.createSheet(in: ideas, text: "# 先扔", in: context)
        LibraryStore.trash([loose, early])
        LibraryStore.trash(ideas)

        let trash = LibraryStore.trashContents(in: context)
        #expect(trash.groups.map(\.title) == ["灵感"])
        #expect(trash.sheets.map(\.title) == ["零散"])
        #expect(LibraryStore.isInTrash(kept))
        #expect(LibraryStore.noteSheets(in: context).isEmpty)

        // Its group is still in the trash, so the sheet comes back to 收件箱.
        LibraryStore.restore(early, in: context)
        #expect(early.group?.id == inbox.id)
        LibraryStore.restore(loose, in: context)
        #expect(Set(inbox.orderedSheets.map(\.title)) == ["零散", "先扔"])

        LibraryStore.emptyTrash(in: context)
        try LibraryStore.save(context)
        #expect(LibraryStore.groups(in: context).map(\.title) == ["收件箱"])
        #expect(Set(LibraryStore.sheets(in: context).map(\.title)) == ["零散", "先扔"])
    }

    @Test func duplicatesKeepKeywordsAndWholeGroupTrees() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let inbox = LibraryStore.inbox(in: context)
        let draft = LibraryStore.createSheet(in: inbox, text: "# 原稿", in: context)
        draft.keywords = ["草稿", " 草稿 ", ""]
        LibraryStore.createSheet(in: inbox, text: "# 之后", in: context)
        let copy = try #require(LibraryStore.duplicate(draft, in: context))
        #expect(copy.id != draft.id)
        #expect(copy.keywords == ["草稿"])
        #expect(inbox.orderedSheets.map(\.title) == ["原稿", "原稿", "之后"])

        let novel = LibraryStore.createProject(title: "长篇", in: context)
        let part = LibraryStore.createGroup(title: "第一部", in: novel, in: context)
        LibraryStore.createSheet(in: part, text: "# 第一章", in: context)
        let novelCopy = LibraryStore.duplicate(novel, in: context)
        #expect(novelCopy.title == "长篇 副本")
        #expect(novelCopy.orderedChildren.map(\.title) == ["第一部"])
        #expect(novelCopy.allSheets.map(\.title) == ["第一章"])
        #expect(novelCopy.allSheets.first?.id != part.orderedSheets.first?.id)
    }

    @Test func manuscriptLeavesMaterialOutOfCountsAndExport() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let novel = LibraryStore.createProject(title: "雨夜", in: context)
        let chapters = LibraryStore.createGroup(title: "正文", in: novel, in: context)
        let people = LibraryStore.createGroup(title: "人物", in: novel, isMaterial: true, in: context)
        LibraryStore.createSheet(in: chapters, text: "# 第一章\n\n她推开门。", in: context)
        LibraryStore.createSheet(in: chapters, text: "# 第二章\n\n雨停了。", in: context)
        LibraryStore.createSheet(in: chapters, text: "# 备忘\n\n别忘了伏笔。", isMaterial: true, in: context)
        LibraryStore.createSheet(in: people, text: "# 林舟\n\n店主。", in: context)

        #expect(novel.manuscriptSheets.map(\.title) == ["第一章", "第二章"])
        #expect(people.manuscriptSheets.map(\.title) == ["林舟"])
        #expect(novel.statistics == TextStatistics(markdown: "# 第一章\n\n她推开门。")
            + TextStatistics(markdown: "# 第二章\n\n雨停了。"))
        let document = try #require(LibraryExport.document(for: .group(novel.id), in: context))
        #expect(document.title == "雨夜")
        #expect(document.sheets.count == 2)
    }

    @Test func doubleLinksOpenTheSheetInTheSameProjectAndBacklinksFollowThem() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let other = LibraryStore.createProject(title: "另一部", in: context)
        let novel = LibraryStore.createProject(title: "小说", in: context)
        let elsewhere = LibraryStore.createSheet(in: other, text: "# 林舟\n\n另一部里的林舟。", in: context)
        let person = LibraryStore.createSheet(in: novel, text: "# 林舟\n\n书店的常客。", in: context)
        let chapter = LibraryStore.createSheet(
            in: novel, text: "# 第一章\n\n她想起 [[林舟|那个人]]，又想起 [[林舟#过去]]。", in: context)
        let note = LibraryStore.createSheet(in: LibraryStore.inbox(in: context), text: "# 随手\n\n记得 [[ 林舟 ]]。",
                                            in: context)
        elsewhere.createdAt = Date(timeIntervalSince1970: 100)
        person.createdAt = Date(timeIntervalSince1970: 200)

        #expect(LibraryStore.sheet(titled: "林舟", near: chapter, in: context)?.id == person.id)
        // Outside both projects the older sheet wins.
        #expect(LibraryStore.sheet(titled: "林舟", near: note, in: context)?.id == elsewhere.id)
        #expect(LibraryStore.sheet(titled: "没有的", near: chapter, in: context) == nil)
        #expect(LibraryStore.backlinks(to: person, in: context).map(\.id) == [chapter.id])
        #expect(LibraryStore.backlinks(to: elsewhere, in: context).map(\.id) == [note.id])

        LibraryStore.trash([person])
        #expect(LibraryStore.sheet(titled: "林舟", near: chapter, in: context)?.id == elsewhere.id)
        #expect(Set(LibraryStore.backlinks(to: elsewhere, in: context).map(\.id)) == [chapter.id, note.id])
    }

    @Test func keywordsCountSheetsOnceWhetherKeptOrWritten() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let inbox = LibraryStore.inbox(in: context)
        let first = LibraryStore.createSheet(in: inbox, text: "# 甲\n\n#线索 #人物/林舟", in: context)
        first.keywords = ["草稿"]
        let second = LibraryStore.createSheet(in: inbox, text: "# 乙\n\n第 #3 场 #线索", in: context)
        second.keywords = ["草稿", "线索"]
        let thrown = LibraryStore.createSheet(in: inbox, text: "# 丙\n\n#线索", in: context)
        LibraryStore.trash([thrown])

        let counts = LibraryStore.keywordCounts(in: context)
        #expect(Dictionary(uniqueKeysWithValues: counts.map { ($0.keyword, $0.count) })
            == ["草稿": 2, "线索": 2, "人物/林舟": 1])
        #expect(counts.last?.keyword == "人物/林舟")
        #expect(LibraryStore.sheet(second, has: "线索"))
        #expect(!LibraryStore.sheet(second, has: "3"))
    }

    @Test func screenplayProjectsGetRowsUnderProjects() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let short = StoryProject(title: "短剧", createdAt: Date(timeIntervalSince1970: 100))
        let film = StoryProject(title: "电影", createdAt: Date(timeIntervalSince1970: 200))
        context.insert(short)
        context.insert(film)
        LibraryStore.createProject(title: "小说", in: context)

        #expect(LibraryStore.syncScreenplayRows(projects: [film, short], in: context))
        #expect(LibraryStore.roots([.project, .screenplay], in: context).map(\.title) == ["小说", "短剧", "电影"])
        #expect(!LibraryStore.syncScreenplayRows(projects: [film, short], in: context))

        short.title = "短剧 第二版"
        #expect(LibraryStore.syncScreenplayRows(projects: [short], in: context))
        try LibraryStore.save(context)
        let rows = LibraryStore.roots([.project, .screenplay], in: context)
        #expect(rows.map(\.title) == ["小说", "短剧 第二版"])
        #expect(rows.last?.screenplayProjectID == short.id)
    }

    @Test func goalsReadTheirStateAsTheRingsShowIt() throws {
        let about = WritingGoal(comparison: .about, target: 1000)
        #expect(about.state(850) == .underway)
        #expect(about.state(900) == .reached)
        #expect(about.state(1100) == .reached)
        #expect(about.state(1101) == .exceeded)
        let most = WritingGoal(comparison: .atMost, target: 500)
        #expect(most.state(500) == .reached)
        #expect(most.state(501) == .exceeded)

        let morning = Date(timeIntervalSince1970: 1_800_000_000)
        var daily = WritingGoal(comparison: .perDay, target: 300)
        #expect(daily.measured(5000, on: morning) == 0)
        daily = try #require(daily.startingDay(with: 5000, on: morning))
        #expect(daily.startingDay(with: 5100, on: morning) == nil)
        #expect(daily.measured(5200, on: morning) == 200)
        #expect(daily.state(5300, on: morning) == .reached)
        #expect(daily.measured(5300, on: morning.addingTimeInterval(86_400)) == 0)

        let due = WritingGoal(comparison: .atLeast, target: 1000, deadline: morning.addingTimeInterval(86_400 * 4))
        #expect(due.dailyQuota(0, on: morning) == 200)
        #expect(WritingGoal(comparison: .about, target: 800).summary == "大约 800 字")
    }
}
