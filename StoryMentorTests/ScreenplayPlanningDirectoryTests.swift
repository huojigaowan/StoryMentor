import Foundation
import SwiftData
import Testing
@testable import StoryMentor

struct ScreenplayPlanningDirectoryTests {
    @Test func boardIdeasAreNotListedAsMaterials() {
        let idea = ScreenplayBeat(title: "灵感：反派是姐姐", body: "还没决定")
        let entry = ScreenplayBeat(title: "沈清晏", body: "法医", templateAreaRaw: WorkshopArea.characters.rawValue)
        let sections = ScreenplayPlanningDirectoryPolicy.sections(beats: [idea, entry], document: nil, search: "")
        #expect(sections.flatMap(\.beats).map(\.id) == [entry.id])
        #expect(ScreenplayPlanningDirectoryPolicy.sections(beats: [idea], document: nil, search: "反派").isEmpty)
    }

    @Test func largeDirectoryPreservesEveryRecordAndSavedGeometry() {
        let areas: [WorkshopArea] = [.genre, .premise, .characters, .events, .outline, .prop, .expression]
        let beats = (0..<150).map { index in
            ScreenplayBeat(title: "资料 \(index)", body: String(repeating: "原文不能被摘要覆盖。", count: 80),
                x: Double(48 + index * 24), y: Double(72 + index * 12), width: 312, height: 216,
                templateAreaRaw: areas[index % areas.count].rawValue)
        }
        let sections = ScreenplayPlanningDirectoryPolicy.sections(beats: beats, document: nil, search: "")
        let displayed = sections.flatMap(\.beats)
        #expect(sections.map(\.group) == StoryMaterialGroup.allCases)
        #expect(displayed.count == 150)
        #expect(Dictionary(uniqueKeysWithValues: displayed.map { ($0.id, $0) })
            == Dictionary(uniqueKeysWithValues: beats.map { ($0.id, $0) }))
    }

    @Test func searchFindsTextBeyondPreviewAndOnlyFiltersPresentation() {
        let body = String(repeating: "很长的前文。", count: 500) + "关键道具：玉佩👨‍👩‍👧‍👦。"
        let found = ScreenplayBeat(title: "人物的秘密", body: body,
            templateAreaRaw: WorkshopArea.characters.rawValue)
        let unrelated = ScreenplayBeat(title: "另一件事", body: "短资料")
        #expect(!ScreenplayPlanningDirectoryPolicy.preview(body).contains("玉佩"))
        let sections = ScreenplayPlanningDirectoryPolicy.sections(beats: [unrelated, found], document: nil, search: "  玉佩  ")
        #expect(sections.flatMap(\.beats).map(\.id) == [found.id])
        #expect(sections.first?.beats.first?.body == body)
        #expect(ScreenplayPlanningDirectoryPolicy.sections(beats: [found], document: nil, search: "不存在").isEmpty)
        #expect(ScreenplayPlanningDirectoryPolicy.sections(beats: [found], document: nil, search: "\n  ").count == 1)
    }

    @Test func cardsLockedByEarlierVersionsRemainReadableWithStableIDsAndFullText() {
        var card = WorkshopCard(area: .characters, title: "人物：沈清晏")
        card.draft = "已锁定的人物原文。\n" + String(repeating: "她决定公开证据。", count: 100)
        card.activeLockID = UUID()
        let beat = ScreenplayBeat(id: card.id, title: card.title, body: card.draft,
            templateAreaRaw: card.area.rawValue, workshopCardID: card.id)
        let document = StoryWorkshop(projectID: UUID(), cards: [card], spec: SeriesPlanSpec(episodeCount: 49, ending: ""))
        let sections = ScreenplayPlanningDirectoryPolicy.sections(beats: [beat], document: document, search: "人物")
        #expect(sections.flatMap(\.beats) == [beat])
        #expect(document.cards.first?.activeLockID == card.activeLockID)
        #expect(sections.first?.beats.first?.body == card.draft)
    }

    @Test func everyCardTypeBelongsToExactlyOneOfTheSixGroups() {
        for area in WorkshopArea.allCases where area != .manuscript {
            #expect(StoryMaterialGroup.allCases.filter { $0.areas.contains(area) } == [area.materialGroup])
        }
        for group in StoryMaterialGroup.allCases {
            #expect(group.areas.contains(group.blankArea))
            // A blank entry must never turn into a permanent 全局定案 when locked.
            #expect(!WorkshopGlobalPolicy.isGlobal(area: group.blankArea))
        }
        #expect(StoryMaterialGroup.allCases.map(\.title) == ["故事类型", "故事方向", "人物", "世界与设定", "情节与大纲", "分集梗概"])
        #expect(ScreenplayPlanningDirectoryPolicy.group(of: ScreenplayBeat(title: "自由")) == .plot)
    }

    @MainActor
    @Test func blankEntriesGetATypeAndAFreeCardBecomesAnEntryWithItsWords() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "资料分组")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let workshop = try WorkshopSession(projectID: project.id, store: .project(project.id))
        let controller = ScreenplayPlanningController(session: session, workshop: workshop)

        let blankID = try #require(controller.addTemplate(StoryMaterialGroup.characters.blankArea))
        let blank = try #require(controller.plan.beats.first { $0.id == blankID })
        #expect(blank.body.isEmpty)
        #expect(blank.templateArea == .characters)
        let cardID = try #require(blank.workshopCardID)
        controller.editText(blankID, title: "沈清晏", body: "法医。不知道父亲还活着。")
        controller.flushTextEdits()
        #expect(workshop.card(cardID)?.draft == "法医。不知道父亲还活着。")

        let freeID = controller.addBeat()
        controller.editText(freeID, title: "渡口", body: "每晚只开一班船。")
        controller.flushTextEdits()
        #expect(controller.plan.beats.first { $0.id == freeID }?.workshopCardID == nil)
        #expect(controller.addTemplate(.location, replacing: freeID) == freeID)
        let converted = try #require(controller.plan.beats.first { $0.id == freeID })
        #expect(converted.title == "渡口")
        #expect(converted.body == "每晚只开一班船。")
        #expect(converted.workshopCardID != nil)
        #expect(ScreenplayPlanningDirectoryPolicy.group(of: converted) == .world)
    }

    @Test func presentationPreviewIsBoundedAndPreservesWholeGraphemes() {
        #expect(ScreenplayPlanningDirectoryPolicy.preview("  第一行\n\n第二行\t末尾  ") == "第一行 第二行 末尾")
        #expect(ScreenplayPlanningDirectoryPolicy.preview("👨‍👩‍👧‍👦甲乙丙", limit: 2) == "👨‍👩‍👧‍👦甲")
        #expect(ScreenplayPlanningDirectoryPolicy.preview(String(repeating: "字", count: 100_000)).count == 100)
        #expect(ScreenplayPlanningDirectoryPolicy.preview("\n\t ").isEmpty)
        #expect(ScreenplayPlanningDirectoryPolicy.preview("正文", limit: 0).isEmpty)
    }
}
