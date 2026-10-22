import Foundation
import PDFKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ProjectDeliveryExportTests {
    @Test func theTablesAndWhatIsLeftToSortReachTheWholeSeriesDelivery() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "新分类整剧交付")
        container.mainContext.insert(project)
        // The three tables, and older types still waiting in 待整理.
        let entries: [(StoryMaterialGroup, WorkshopArea, String)] = [
            (.premise, .premise, "如果小城每天忘记一个人的名字。"),
            (.theme, .theme, "信任来自愿意承担记忆的代价。"),
            (.characters, .characters, "林乔追寻妹妹，同时害怕被遗忘。"),
            (.antagonism, .conflict, "城主抹去名字，妹妹拒绝姐姐的保护。"),
            (.plot, .structure, "因为名字消失，林乔偷出名册，最终公开真相。"),
            (.world, .world, "小城夜禁，钟响后无人获准离开。"),
            (.episodes, .outline, "第一集林乔发现妹妹的名字不见了。"),
        ]
        let bodies = Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.2) })
        var plan = ScreenplayStoryPlan()
        for (group, area, body) in entries {
            plan.beats.append(.init(title: group == .characters ? "林乔" : area.title,
                                    body: body, templateAreaRaw: area.rawValue))
        }
        let oldSynopsis = "旧梗概补充：真相公开后，小城恢复记忆。"
        let oldRelationship = "旧关系补充：姐姐曾替妹妹承担过债务。"
        let oldTimeline = "旧时间事实：钟声每天九点响起。"
        let oldInformation = "旧知情事实：城主知道名册的藏处。"
        for (area, body) in [(WorkshopArea.synopsis, oldSynopsis), (.relationships, oldRelationship),
                             (.timeline, oldTimeline), (.information, oldInformation)] {
            plan.beats.append(.init(title: area.title, body: body, templateAreaRaw: area.rawValue))
        }

        let snapshot = ProjectDeliveryExport.snapshot(project: project, plan: plan, workshop: nil)
        #expect(snapshot.synopsis.contains(try #require(bodies[.plot])))
        #expect(snapshot.synopsis.contains(oldSynopsis))
        #expect(!snapshot.synopsis.contains(oldTimeline))
        #expect(!snapshot.synopsis.contains(oldInformation))
        #expect(snapshot.characters.contains(try #require(bodies[.characters])))
        #expect(snapshot.characters.contains(try #require(bodies[.antagonism])))
        #expect(snapshot.characters.contains(oldRelationship))
        #expect(snapshot.names == ["林乔"])
        for text in bodies.values { #expect(snapshot.board.contains(text)) }
        #expect(snapshot.board.contains(oldTimeline))
        #expect(snapshot.board.contains(oldInformation))

        let files = try ProjectDeliveryExport.files(snapshot, includeEmptyEpisodes: false)
        func comparablePDFText(_ text: String) -> String {
            // PDFKit can extract compatible CJK glyphs and add layout breaks.
            // Normalize both sides identically; retain every nonspacing
            // character, punctuation included, in its original order.
            text.precomposedStringWithCompatibilityMapping
                // PDFKit reports this CJK radical glyph for the same printed 见.
                .replacingOccurrences(of: "⻅", with: "见")
                .filter { !$0.isWhitespace }
        }
        func pdfText(_ part: String) throws -> String {
            let file = try #require(files.first { $0.name == ManuscriptExport.filename(project.title, part) })
            let document = try #require(PDFDocument(data: file.data))
            return comparablePDFText(document.string ?? "")
        }
        let synopsisPDF = try pdfText("02-梗概")
        #expect(synopsisPDF.contains(comparablePDFText(try #require(bodies[.plot]))))
        #expect(synopsisPDF.contains(comparablePDFText(oldSynopsis)))
        #expect(!synopsisPDF.contains("尚无情节资料"))
        let peoplePDF = try pdfText("03-人设")
        #expect(peoplePDF.contains(comparablePDFText(try #require(bodies[.antagonism]))))
        #expect(peoplePDF.contains(comparablePDFText(oldRelationship)))
        let combined = try pdfText("00-整剧合订")
        for text in bodies.values { #expect(combined.contains(comparablePDFText(text))) }
    }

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

    @Test(arguments: ["", "   \n  ", "仅供审阅 REVIEW-ONLY"])
    func deliveryWatermarkIsOptInAndNeverAddsAWarning(watermark: String) throws {
        let project = StoryProject(title: "交付水印回归")
        var plan = ScreenplayStoryPlan()
        let beat = ScreenplayBeat(title: "第一幕", body: "她推开门，发现失踪多年的信。")
        plan.beats = [beat]
        plan.place(beat.id, episode: 1, lane: "beats", start: 1)
        let snapshot = ProjectDeliveryExport.snapshot(project: project, plan: plan, workshop: nil)
        let files = try ProjectDeliveryExport.files(snapshot, watermark: watermark)
        let requested = watermark.trimmingCharacters(in: .whitespacesAndNewlines)
        for file in files {
            #expect(file.watermark == requested)
            let pdf = try #require(PDFDocument(data: file.data))
            #expect(pdf.pageCount > 0)
            let text = (pdf.string ?? "").precomposedStringWithCompatibilityMapping
                .filter { !$0.isWhitespace }
            #expect(!text.contains("可见水印嵌在页面中"))
            #expect(!text.contains("不保证无法去除"))
            #expect(!text.contains("交付水印回归·剧本工作室"))
            #expect(pdf.documentAttributes?[PDFDocumentAttribute.subjectAttribute] == nil)
            if !requested.isEmpty {
                #expect(text.contains("REVIEW-ONLY"))
            }
        }
        if requested.isEmpty, watermark.isEmpty,
           let outline = files.first(where: { $0.name.contains("01-大纲") }) {
            Attachment.record(Array(outline.data), named: "unwatermarked-delivery.pdf")
        }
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
