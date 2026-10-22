import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct FilmStudyTests {
    private func filled() -> FilmStudy {
        var study = FilmStudy(title: "活着", director: "张艺谋", writer: "余华、芦苇", year: "1994", runtime: "132 分钟",
                              logline: "败家少爷历经乱世，只剩活着", protagonist: "福贵：想让一家人活下去",
                              centralQuestion: "福贵一家能不能熬过去？", ending: "福贵与外孙、老牛相依",
                              takeaways: "苦难靠重复堆积\n每次失去都由上一次“好转”触发")
        var first = FilmStudyScene(start: "00:01:20", end: "00:04:05", setting: "内", place: "赌场", time: "夜",
                                   characters: "福贵、龙二", trigger: "福贵又来赌", buildup: "越输越押\n押上祖宅",
                                   want: "福贵想翻本", obstacle: "龙二做局", expectation: "赢回来",
                                   outcome: "输掉祖宅", value: "家业", valueBefore: .positive, valueAfter: .negative,
                                   surface: "谈笑风生", intent: "龙二想要祖宅", subtext: "“少爷，签了吧。”",
                                   question: "福贵怎么跟家里交代？", notes: "长镜头 | 灯笼")
        first.notes += "\n字面的 <br> 与反斜杠 \\"
        let second = FilmStudyScene(start: "00:04:05", place: "徐家大院", time: "日", trigger: "债主上门")
        study.scenes = [first, second]
        return study
    }

    /// Parsing gives new scene IDs; compare what was written.
    private func sameContent(_ lhs: FilmStudy, _ rhs: FilmStudy) -> Bool {
        lhs.keepingIdentity(of: rhs) == rhs
    }

    @Test func aFilledFilmReadsBackFromItsMarkdown() {
        let study = filled()
        let markdown = FilmStudyMarkdown.render(study)
        #expect(markdown.hasPrefix("# 活着\n\n> 张艺谋 · 1994 · 132 分钟 · 2 场\n"))
        #expect(markdown.contains("## 第 1 场　内 · 赌场 · 夜"))
        #expect(markdown.contains("| 时间码 | 00:01:20 – 00:04:05 |\n| --- | --- |"))
        #expect(markdown.contains("| 价值变化 | 家业：＋ → － |"))
        #expect(markdown.contains("| 堆积 | 越输越押<br>押上祖宅 |"))
        #expect(markdown.contains("长镜头 \\| 灯笼"))
        let read = FilmStudyMarkdown.parse(markdown)
        #expect(sameContent(read, study))
        #expect(FilmStudyMarkdown.render(read) == markdown)
        #expect(FilmStudyMarkdown.isFilmStudy(markdown))
    }

    @Test func theTablesAreTheLibrarysOwnTables() {
        let markdown = FilmStudyMarkdown.render(filled())
        let tables = LibraryTextObject.objects(in: markdown).filter { $0.kind == .table }
        // The profile and one per scene, each two columns, with the escaped cells decoded.
        #expect(tables.count == 3)
        #expect(tables.allSatisfy { $0.rows.allSatisfy { $0.count == 2 } })
        #expect(tables[1].rows.first == ["时间码", "00:01:20 – 00:04:05"])
        #expect(tables[1].rows.contains(["堆积", "越输越押\n押上祖宅"]))
        #expect(MarkdownXL.title(of: markdown) == "活着")
    }

    @Test func aNewFilmStartsWithOneEmptySceneAndAPlaceholderTitle() {
        let markdown = FilmStudyMarkdown.template
        #expect(MarkdownXL.title(of: markdown) == FilmStudyMarkdown.untitled)
        let read = FilmStudyMarkdown.parse(markdown)
        #expect(read.title.isEmpty)
        #expect(read.scenes.count == 1)
        #expect(read.scenes[0].isEmpty)
        #expect(FilmStudyMarkdown.isFilmStudy(""))
        #expect(!FilmStudyMarkdown.isFilmStudy("# 第一章\n\n雨夜。"))
    }

    @Test func handWrittenMarkdownKeepsWhatTheFormHasNoRowFor() {
        let markdown = """
        # 教父

        前言段落

        ## 影片档案

        | 导演 | 科波拉 |
        | --- | --- |
        | 摄影 | 戈登·威利斯 |

        ## 第 1 场 内 · 书房 · 日

        | 时间码 | 0:00 – 6:30 |
        | --- | --- |
        | 触发 | 婚礼当天有人求情 |
        | 配乐 | 圆舞曲 |

        镜头一直很暗

        ## 我的补充

        要再看一遍
        """
        let read = FilmStudyMarkdown.parse(markdown)
        #expect(read.title == "教父")
        #expect(read.director == "科波拉")
        #expect(read.scenes.count == 1)
        let scene = read.scenes[0]
        // No 场次与地点 row: the heading gives the place.
        #expect(scene.setting == "内" && scene.place == "书房" && scene.time == "日")
        #expect(scene.start == "0:00" && scene.end == "6:30")
        #expect(scene.trigger == "婚礼当天有人求情")
        #expect(scene.notes == "配乐：圆舞曲\n镜头一直很暗")
        #expect(read.takeaways == "前言段落\n摄影：戈登·威利斯\n## 我的补充\n要再看一遍")
    }

    @Test func timeCodesAreReadAsTypedWhileWatching() {
        #expect(FilmStudyTimecode.normalized("1234") == "00:12:34")
        #expect(FilmStudyTimecode.normalized("5") == "00:00:05")
        #expect(FilmStudyTimecode.normalized("11234") == "01:12:34")
        #expect(FilmStudyTimecode.normalized("1:2:3") == "01:02:03")
        #expect(FilmStudyTimecode.normalized("12:34") == "00:12:34")
        #expect(FilmStudyTimecode.normalized("12：34") == "00:12:34")
        #expect(FilmStudyTimecode.normalized(" 片尾 ") == "片尾")
        #expect(FilmStudyTimecode.normalized("199") == "199")
        #expect(FilmStudyTimecode.duration(from: "00:01:20", to: "00:04:05") == "2分45秒")
        #expect(FilmStudyTimecode.duration(from: "00:04:05", to: "00:01:20") == nil)
        #expect(FilmStudyTimecode.runtimeSeconds("132 分钟") == 7920)
        #expect(FilmStudyTimecode.runtimeSeconds("2:12:00") == 7920)
        #expect(FilmStudyTimecode.runtimeSeconds("") == nil)
        #expect(filled().reachedSeconds == 245)
    }

    @Test func aSceneTurnsWhenItsValueChangesCharge() {
        var scene = FilmStudyScene()
        #expect(scene.turn == .unknown)
        scene.valueBefore = .positive
        #expect(scene.turn == .unknown)
        scene.valueAfter = .negative
        #expect(scene.turn == .falling)
        scene.valueBefore = .negative
        #expect(scene.turn == .flat)
        scene.valueAfter = .positive
        #expect(scene.turn == .rising)
        #expect(FilmStudyCharge(reading: "+") == .positive && FilmStudyCharge(reading: "负") == .negative)
    }

    @Test func filmStudiesIsOneFixedProjectThatNewSheetsFillAsFilms() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let films = LibraryStore.filmStudies(in: context)
        #expect(LibraryStore.filmStudies(in: context).id == films.id)
        #expect(films.title == "拉片" && films.kind == .filmStudy)

        let film = LibraryStore.createSheet(in: films, in: context)
        #expect(film.text == FilmStudyMarkdown.template)
        #expect(film.isFilmStudy)
        let note = LibraryStore.createSheet(in: LibraryStore.inbox(in: context), in: context)
        #expect(note.text.isEmpty && !note.isFilmStudy)
        // Films are not notes.
        #expect(!LibraryStore.noteSheets(in: context).contains { $0.id == film.id })

        #expect(try LibraryStore.rename(films, to: "别的", in: context) == false)
        LibraryStore.trash(films)
        #expect(!films.isTrashed)
        let folder = LibraryStore.createGroup(title: "文件夹", in: nil, kind: .notes, in: context)
        LibraryStore.move(folder, to: films, in: context)
        #expect(folder.parent == nil)
        let project = LibraryStore.createProject(title: "长篇", in: context)
        LibraryStore.move(films, to: project, in: context)
        #expect(films.parent == nil)
    }

    @Test func aFilmIsAlwaysItsFormAndNeverJoinsAnotherSheet() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let films = LibraryStore.filmStudies(in: context)
        let first = LibraryStore.createSheet(in: films, in: context)
        let second = LibraryStore.createSheet(in: films, in: context)
        let note = LibraryStore.createSheet(in: LibraryStore.inbox(in: context), text: "随手记", in: context)

        // A tab holding a film shows that film's form, even beside a note or from the trash.
        #expect([note, second].shownFilm?.id == second.id)
        #expect([note].shownFilm == nil)
        LibraryStore.trash([first])
        #expect([first].shownFilm?.id == first.id)
        LibraryStore.restore(first, in: context)

        // One film, one sheet: no 接合, no 合并.
        #expect(!LibraryStore.glue([first, second]))
        #expect(first.glueID == nil && second.glueID == nil)
        #expect(LibraryStore.merge([first, second], in: context) == nil)
        #expect(films.orderedSheets.count == 2)
    }

    @Test func theFormWritesOnlyAfterAnEditAndAdoptsTextWrittenElsewhere() {
        let original = FilmStudyMarkdown.render(filled())
        let document = FilmStudyDocument(sheetID: UUID(), text: original)
        var written: [String] = []
        document.write = { written.append($0) }
        // Read only: nothing is rewritten, not even when every editor is asked to write.
        document.publish(force: true)
        #expect(written.isEmpty)

        let firstID = document.study.scenes[0].id
        document.set(\.outcome, of: firstID, to: "输光家产")
        document.publish()
        #expect(written.count == 1)
        #expect(written[0].contains("| 结果 | 输光家产 |"))

        // Another editor writes: the form reads it and keeps its cards.
        let elsewhere = written[0].replacingOccurrences(of: "输光家产", with: "输掉一切")
        document.adopt(elsewhere)
        #expect(document.study.scenes[0].outcome == "输掉一切")
        #expect(document.study.scenes[0].id == firstID)
    }

    @Test func addingASceneStartsWhereThePreviousOneEndsAndUndoes() {
        let document = FilmStudyDocument(sheetID: UUID(), text: FilmStudyMarkdown.render(filled()))
        let undo = UndoManager()
        undo.groupsByEvent = false
        let firstID = document.study.scenes[0].id
        undo.beginUndoGrouping()
        let made = document.addScene(after: firstID, undoManager: undo)
        undo.endUndoGrouping()
        #expect(document.study.scenes.map(\.id)[1] == made)
        #expect(document.scene(made)?.start == "00:04:05")
        undo.undo()
        #expect(document.study.scenes.count == 2)
        #expect(document.scene(made) == nil)
    }
}
