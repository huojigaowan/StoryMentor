import Foundation
import PDFKit
import SwiftData
import Testing
@testable import StoryMentor

/// 场次、地点、页数在侧栏、报告、打印里是同一个口径；改名不丢别的分集；导出不留下 XML 不认的字符。
@MainActor
struct ScreenplayConsistencyTests {
    private let styles = ScreenplayElementStyleDefinition.defaultStyles(for: .standard)

    private func resolved(_ text: String, _ assignments: [ScreenplayParagraphElementAssignment] = []) -> [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: text, assignments: assignments, styles: styles)
    }

    // MARK: 替换

    @Test func differenceReplacesOnlyTheChangedStretch() throws {
        let edit = try #require(ScreenplayTextReplacement.difference(from: "甲乙丙", to: "甲丁丙"))
        #expect(edit.range == NSRange(location: 1, length: 1))
        #expect(edit.replacement == "丁")
        #expect(ScreenplayTextReplacement.difference(from: "一样", to: "一样") == nil)
        // 不把两个 UTF-16 单元组成的字切开。
        let emoji = try #require(ScreenplayTextReplacement.difference(from: "a😀b", to: "a😁b"))
        #expect(emoji.range == NSRange(location: 1, length: 2))
        #expect(emoji.replacement == "😁")
    }

    @Test func findReplacementsAreOneEditPerMatch() {
        let text = "内. 房间 - 夜\n\n陈默看着陈默。\n"
        var query = ScreenplayFindQuery()
        query.find = "陈默"
        let matches = ScreenplayFinder.matches(in: text, query: query, paragraphs: resolved(text))
        let edits = ScreenplayFinder.replacements(matches, with: "陈墨")
        #expect(edits.count == 2)
        #expect(edits.allSatisfy { $0.range.length == 2 && $0.replacement == "陈墨" })
    }

    // MARK: 改名

    @Test func renamingAnotherEpisodeKeepsItsManualCueAssignment() {
        let text = "内. 房间 - 夜\n\n林岚\n这张票是我的。\n"
        let cue = ScreenplayParagraphElementAssignment(
            paragraphIndex: 2, elementStyleID: ScreenplayElementStyleID.character, textFingerprint: "林岚")
        let result = ScreenplayCharacterRenamer.renaming("林岚", to: "林溪", in: text, assignments: [cue], styles: styles)
        #expect(result.count == 1)
        #expect(result.text.contains("林溪\n这张票是我的。"))
        let kept = result.assignments.first { $0.id == cue.id }
        #expect(kept?.textFingerprint == "林溪")
        #expect(kept?.paragraphIndex == 2)
        // 改完以后这一行仍按作者的指定是人物。
        let after = resolved(result.text, result.assignments)
        #expect(after.first { $0.index == 2 }?.type == .character)
    }

    @Test func newNameWithALineBreakIsRefused() {
        let text = "内. 房间 - 夜\n\n林岚\n好。\n"
        #expect(ScreenplayCharacterRenamer.replacements("林岚", to: "林\n溪", in: text, paragraphs: resolved(text)).isEmpty)
    }

    /// AI 写的稿子里同一个人常有几种同音写法：人物行是“沈青颜”，动作里是“沈清晏”。
    @Test func soundAlikeSpellingsAreOfferedAndRenamedTogether() {
        let first = "内. 账房 - 夜\n\n沈青颜\n回来了。\n\n沈清晏放轻脚步。\n"
        let second = "内. 院子 - 夜\n\n沈清晏走到账台前。\n\n沈晴\n嫂嫂。\n"
        let survey = ScreenplayCharacterRenameSurvey(episodes: [
            .init(isCurrent: true, text: first, paragraphs: resolved(first)),
            .init(isCurrent: false, text: second, paragraphs: resolved(second)),
        ])
        let alikes = survey.soundAlikes(of: "沈青颜")
        #expect(alikes.map(\.name) == ["沈清晏"])
        #expect(alikes.first?.count == 2)
        #expect(alikes.first?.isSpeaker == false)
        #expect(survey.count(of: ["沈青颜", "沈清晏"]) == .init(current: 2, others: 1, otherEpisodes: 1))
        let result = ScreenplayCharacterRenamer.renaming(["沈青颜", "沈清晏"], to: "沈清烟", in: first,
                                                         assignments: [], styles: styles)
        #expect(result.count == 2)
        #expect(result.text == "内. 账房 - 夜\n\n沈清烟\n回来了。\n\n沈清烟放轻脚步。\n")
        // 一个字的名字、英文名不找同音写法。
        #expect(survey.soundAlikes(of: "沈").isEmpty)
    }

    @Test func renameAcrossEpisodesSnapshotsEveryChangedEpisode() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "跨集改名")
        context.insert(project)
        let first = StoryEpisode(ordinal: 1, title: "第1集", bodyText: "内. 房间 - 夜\n\n陈默\n好。\n")
        let second = StoryEpisode(ordinal: 2, title: "第2集", bodyText: "内. 站台 - 夜\n\n林岚\n车来了。\n\n陈默看着林岚。\n")
        for episode in [first, second] {
            episode.project = project
            context.insert(episode)
        }
        defer {
            for id in [first.id, second.id] {
                if let root = try? ScreenplayVersionStore.root(for: id) { try? FileManager.default.removeItem(at: root) }
            }
        }
        project.activeEpisodeID = first.id
        project.screenplayText = first.bodyText
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context,
                                              editor: FountainEditorController())

        // 面板列出全剧的人物（这一集的在前），数的是全剧的处数。
        let survey = try #require(session.characterRenameSurvey())
        #expect(survey.speakers == ["陈默", "林岚"])
        #expect(survey.count(of: "林岚") == .init(current: 0, others: 2, otherEpisodes: 1))

        let changed = session.renameCharacterEverywhere("林岚", to: "林溪")
        #expect(changed == 2)
        #expect(!session.showsError)
        #expect(second.bodyText.contains("林溪\n车来了。"))
        #expect(second.bodyText.contains("陈默看着林溪。"))
        #expect(project.screenplayText == first.bodyText)
        let secondState = try #require(try ProjectPersistenceStore.existingScreenplayState(documentID: second.id, in: context))
        let snapshot = try #require(secondState.revisions.first)
        #expect(snapshot.title == "角色改名：林岚 → 林溪")
        #expect(snapshot.fountainText.contains("林岚\n车来了。"))
        #expect(second.activeRevisionID == snapshot.id)
    }

    // MARK: 场次

    @Test func scenesBeforeTheFirstHeadingAreSceneZeroAndBlankLinesAreNotAScene() {
        let withPrelude = ScreenplayScenes.split(resolved("淡入：\n\n内. 房间 - 夜\n\n动作。\n"))
        #expect(withPrelude.map(\.number) == [0, 1])
        #expect(withPrelude[0].title == "场景标题之前")
        let blank = ScreenplayScenes.split(resolved("\n\n内. 房间 - 夜\n\n动作。\n"))
        #expect(blank.map(\.number) == [1])
    }

    @Test func authorAssignedHeadingCountsInTheSidebarAndTheReports() throws {
        let text = "就这样开始\n\n她坐下。\n\n内. 院子 - 夜\n\n风。\n"
        let heading = ScreenplayParagraphElementAssignment(
            paragraphIndex: 0, elementStyleID: ScreenplayElementStyleID.sceneHeading, textFingerprint: "就这样开始")
        let overrides = ScreenplayScenes.headingOverrides(assignments: [heading], styles: styles)
        let sidebar = FountainParser.scenes(in: text, overrides: overrides).filter(\.hasHeading)
        let reports = ScreenplayScenes.split(resolved(text, [heading])).filter(\.hasHeading)
        #expect(sidebar.map(\.heading) == ["就这样开始", "内. 院子 - 夜"])
        #expect(reports.map(\.number) == sidebar.map { $0.index + 1 })
        #expect(reports.first?.heading == "就这样开始")
        // 跳转用同一套场次。
        let range = try #require(FountainParser.characterRange(forSceneAt: 1, in: text, overrides: overrides))
        #expect((text as NSString).substring(with: range).hasPrefix("内. 院子"))
        // 文字已经改了的旧指定不算数。
        let stale = [FountainSceneHeadingOverride(lineIndex: 0, textFingerprint: "别的字", isSceneHeading: true)]
        #expect(FountainParser.scenes(in: text, overrides: stale).filter(\.hasHeading).count == 1)
        // 指定成别的元素的场景标题不再开场。
        let demoted = [FountainSceneHeadingOverride(lineIndex: 4, textFingerprint: "内. 院子 - 夜", isSceneHeading: false)]
        #expect(FountainParser.scenes(in: text, overrides: demoted).filter(\.hasHeading).isEmpty)
    }

    @Test func locationReportGroupsByPlaceNotByWholeHeading() {
        let text = """
        INT. MOTEL ROOM - DAY

        He waits.

        INT. MOTEL ROOM - LATER

        He leaves.

        1-1荒郊雪地 日 外

        风很大。

        3-1 顾府门前 日 外

        门开着。
        """
        let table = ScreenplayReports.table(.locations, inputs: ScreenplayReportInputs(paragraphs: resolved(text)))
        let byName = Dictionary(table.rows.map { ($0[0], $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byName["MOTEL ROOM"]?[1] == "2")
        #expect(byName["荒郊雪地"] != nil)
        #expect(byName["顾府门前"] != nil)
        #expect(byName["（未标地点）"] == nil)
    }

    // MARK: 分页

    private func longScript() -> String {
        (1...3).map { scene in
            "内. 房间\(scene) - 夜\n\n" + (1...40).map { "第\(scene)场第\($0)行动作，人物走来走去。" }.joined(separator: "\n\n")
        }.joined(separator: "\n\n")
    }

    @Test func paginationIsThePrintedPDFsPagination() throws {
        let text = longScript()
        let document = ScreenplayDocumentOptions()
        let pagination = ScreenplayPrintRenderer.pagination(text: text, assignments: [], styles: styles,
                                                            document: document, production: .standard)
        let data = try #require(ScreenplayPrintRenderer.render(text: text, assignments: [], styles: styles,
            document: document, production: .standard, settings: .init()))
        let pdf = try #require(PDFDocument(data: data))
        #expect(pagination.pages.count == pdf.pageCount)
        #expect(pagination.pages.count >= 3)
        // 页首尾相接，盖住整篇。
        let length = (text as NSString).length
        #expect(pagination.pages.first?.range.location == 0)
        #expect(pagination.pages.last.map { NSMaxRange($0.range) } == length)
        for (previous, next) in zip(pagination.pages, pagination.pages.dropFirst()) {
            #expect(NSMaxRange(previous.range) == next.range.location)
        }
        // 第 2 页从 PDF 第 2 页开头的那段正文开始。
        let secondPage = try #require(pdf.page(at: 1)?.string)
        let start = (text as NSString).substring(with: NSRange(location: pagination.pages[1].range.location,
                                                               length: min(6, length - pagination.pages[1].range.location)))
        func comparable(_ value: String) -> String {
            value.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
        }
        #expect(comparable(secondPage).contains(comparable(start)))
        // 每页是 8/8：各场的八分之一页合起来约等于页数乘 8。
        let total = pagination.sceneEighths.values.reduce(0, +)
        #expect(abs(total - pagination.pages.count * 8) <= pagination.sceneEighths.count)
        #expect(Set(pagination.sceneEighths.keys) == [1, 2, 3])
    }

    @Test func continuedCueDoesNotShiftThePageStart() throws {
        var text = "内. 房间 - 夜\n\n林岚\n"
        for index in 1...160 { text += "这是第\(index)句对白。\n" }
        let pagination = ScreenplayPrintRenderer.pagination(text: text, assignments: [], styles: styles,
                                                            document: ScreenplayDocumentOptions(), production: .standard)
        #expect(pagination.pages.count >= 2)
        let second = try #require(pagination.pages.dropFirst().first)
        #expect((text as NSString).substring(from: second.range.location).hasPrefix("这是第"))
    }

    @Test func pageLengthsReadAsEighths() {
        #expect(ScreenplayPrintRenderer.Pagination.pageLength(eighths: 3) == "3/8 页")
        #expect(ScreenplayPrintRenderer.Pagination.pageLength(eighths: 11) == "1 3/8 页")
        #expect(ScreenplayPrintRenderer.Pagination.pageLength(eighths: 16) == "2 页")
    }

    @Test func sceneReportReadsLengthsFromThePrintedPages() {
        let text = longScript()
        let paragraphs = resolved(text)
        let pagination = ScreenplayPrintRenderer.pagination(text: text, assignments: [], styles: styles,
                                                            document: ScreenplayDocumentOptions(), production: .standard)
        let table = ScreenplayReports.table(.scenes, inputs: ScreenplayReportInputs(paragraphs: paragraphs, pagination: pagination))
        #expect(table.headers.last == "篇幅")
        #expect(table.rows.count == 3)
        #expect(table.rows.allSatisfy { $0.last?.hasSuffix(" 页") == true })
        let statistics = ScreenplayReports.table(.statistics, inputs: ScreenplayReportInputs(paragraphs: paragraphs, pagination: pagination))
        #expect(statistics.rows.contains(["页数（打印版）", "\(pagination.pages.count)"]))
    }

    @Test func wholeSeriesEpisodeUsesThePrintLayout() throws {
        var text = "内. 房间 - 夜\n\n林岚\n"
        for index in 1...160 { text += "这是第\(index)句对白。\n" }
        let slice = ManuscriptExport.EpisodeSlice(ordinal: 1, title: "第1集", status: "剧本页当前正文", text: text,
                                                  print: .init(styles: styles))
        let file = ManuscriptExport.episodeSliceFile(projectTitle: "整剧", episode: slice, names: [])
        let pdf = try #require(PDFDocument(data: file.data))
        let pagination = ScreenplayPrintRenderer.pagination(text: text, assignments: [], styles: styles,
                                                            document: ScreenplayDocumentOptions(), production: .standard)
        #expect(pdf.pageCount == pagination.pages.count)
        #expect((pdf.string ?? "").contains("(CONT'D)"))
        #expect(file.outlineTitle == "第1集")
    }

    // MARK: 导出字符

    @Test func xmlExportDropsCharactersXMLCannotHold() {
        #expect(LibraryDocx.escape("a\u{0}b\u{0B}c\u{FFFF}<\t\n") == "abc&lt;\t\n")
        #expect(LibraryHTML.escape("前\u{1}后") == "前后")
    }
}
