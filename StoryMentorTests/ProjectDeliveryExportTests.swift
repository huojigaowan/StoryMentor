import Foundation
import PDFKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ProjectDeliveryExportTests {
    @Test func wholeSeriesDeliveryPreservesTimelineOrderFragmentsAndAllEpisodes() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "整剧交付测试")
        container.mainContext.insert(project)
        for ordinal in 1...7 {
            let episode = StoryEpisode(ordinal: ordinal, title: "第\(ordinal)集", bodyText: "内. 书房 - 日\n\n第\(ordinal)集独有正文。")
            episode.project = project
            container.mainContext.insert(episode)
        }
        project.activeEpisodeID = project.episodes.first { $0.ordinal == 7 }?.id
        project.screenplayText = "内. 书房 - 夜\n\n第七集实时编辑末尾。"
        var workshop = StoryWorkshop(projectID: project.id, spec: SeriesPlanSpec(episodeCount: 8, ending: ""))
        workshop.spec.episodeCount = 8
        var identity = WorkshopCard(area: .characters, title: "沈青 · 身份")
        identity.draft = "调查员，寻找失踪的姐姐。"
        var motive = WorkshopCard(area: .characters, title: "沈青 · 动机")
        motive.draft = "不愿牺牲无辜者。"
        var synopsis = WorkshopCard(area: .synopsis, title: "全剧梗概")
        synopsis.draft = "从失踪案开始，最终揭开旧城秘密。"
        var discarded = WorkshopCard(area: .characters, title: "废弃人设")
        discarded.draft = "不得交付的废弃设定。"; discarded.archived = true
        workshop.cards = [identity, motive, synopsis, discarded]
        var plan = ScreenplayStoryPlan()
        let late = ScreenplayBeat(title: "后发生", body: "后发生的转折。")
        let early = ScreenplayBeat(title: "先发生", body: "先发生的铺垫。")
        plan.beats = [late, early, .init(id: identity.id, title: "旧快照", body: "陈旧人设", workshopCardID: identity.id)]
        plan.place(late.id, episode: 1, lane: "beats", start: 3)
        plan.place(early.id, episode: 1, lane: "beats", start: 1)
        let snapshot = ProjectDeliveryExport.snapshot(project: project, plan: plan, workshop: workshop)
        #expect(snapshot.outline.range(of: "先发生")!.lowerBound < snapshot.outline.range(of: "后发生")!.lowerBound)
        #expect(snapshot.characters.contains(identity.draft))
        #expect(snapshot.characters.contains(motive.draft))
        #expect(!snapshot.characters.contains("陈旧人设"))
        #expect(!snapshot.characters.contains(discarded.draft))
        #expect(snapshot.synopsis.contains(synopsis.draft))
        #expect(snapshot.episodes.count == 8)
        #expect(snapshot.episodes[6].text == project.screenplayText)
        #expect(snapshot.episodes[7].text.isEmpty)
        let files = try ProjectDeliveryExport.files(snapshot)
        #expect(files.count == 13)
        let bundle = try #require(PDFDocument(data: files[0].data))
        Attachment.record(Array(files[0].data), named: "delivery-qa.pdf")
        let text = (bundle.string ?? "").precomposedStringWithCompatibilityMapping
        #expect(text.contains("第七集实时编辑末尾"))
        #expect(text.contains("第6集独有正文"))
        #expect(text.contains("这一集还没有正文"))
        #expect(text.contains(identity.draft.precomposedStringWithCompatibilityMapping))
        #expect(text.contains(motive.draft.precomposedStringWithCompatibilityMapping))
        #expect(text.contains(synopsis.draft.precomposedStringWithCompatibilityMapping))
        let total = files.dropFirst().compactMap { PDFDocument(data: $0.data)?.pageCount }.reduce(0, +)
        #expect(bundle.pageCount == total)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("delivery-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try ProjectDeliveryExport.write(files, projectTitle: project.title, to: folder)
        let second = try ProjectDeliveryExport.write(files, projectTitle: project.title, to: folder)
        #expect(first != second)
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.path).count == files.count)
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.path).count == files.count)
    }

    @Test func clearingCurrentEpisodeNeverResurrectsOlderText() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "清空测试")
        container.mainContext.insert(project)
        let episode = StoryEpisode(ordinal: 1, title: "第1集", bodyText: "已经删除的旧正文")
        episode.project = project; container.mainContext.insert(episode)
        project.activeEpisodeID = episode.id; project.screenplayText = ""
        let snapshot = ProjectDeliveryExport.snapshot(project: project, plan: .init(), workshop: nil)
        #expect(snapshot.episodes[0].text.isEmpty)
    }

    @Test func invalidPDFDoesNotCreatePartialDelivery() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("invalid-delivery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: (any Error).self) {
            try ProjectDeliveryExport.write([.init(name: "bad.pdf", data: Data(), watermark: "")], projectTitle: "测试", to: folder)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
