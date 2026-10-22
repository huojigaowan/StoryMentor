import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct UnifiedDocumentReferenceTests {
    @Test func renamedFirstLinePreservesOldLinksAndExplicitIdentitySurvivesNamesakes() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let group = LibraryStore.createProject(title: "小说", in: context)
        let person = LibraryStore.createSheet(in: group, text: "# 林舟\n\n旧事。", in: context)
        let chapter = LibraryStore.createSheet(in: group, text: "# 开场\n\n[[林舟]]", in: context)
        let stable = UnifiedDocumentReference(kind: .librarySheet, documentID: person.id, anchor: "过去")
        person.setText("# 林周\n\n## 过去\n\n旧事。")
        #expect(person.linkAliases == ["林舟"])
        #expect(LibraryStore.sheet(titled: "林舟", near: chapter, in: context)?.id == person.id)
        #expect(LibraryStore.backlinks(to: person, in: context).map(\.id) == [chapter.id])
        let other = LibraryStore.createSheet(in: group, text: "# 林周\n\n另一位。", in: context)
        #expect(LibraryStore.linkCandidates("林周", near: chapter, among: [person, other]).count == 2)
        #expect(LibraryStore.sheet(titled: stable.stableURL, near: chapter, in: context)?.id == person.id)
        LibraryStore.trash([person])
        #expect(LibraryStore.sheet(titled: stable.stableURL, near: chapter, in: context) == nil)
        #expect(chapter.text == "# 开场\n\n[[林舟]]", "Link repair must not silently rewrite an open editor.")
    }

    @Test func fixedMarkdownLinksCountAsBacklinksAndCopiesHaveIndependentIdentity() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let group = LibraryStore.createProject(title: "小说", in: context)
        let target = LibraryStore.createSheet(in: group, text: "# 旧题\n诗行", in: context)
        target.writingFormRaw = "poetry"
        target.setText("# 新题\n诗行")
        let origin = LibraryStore.createSheet(in: group,
            text: LibraryDocumentLink.markdown(for: target.id, title: "诗歌"), in: context)
        let copy = try #require(LibraryStore.duplicate(target, in: context))
        #expect(copy.writingFormRaw == "poetry")
        #expect(copy.linkAliases.isEmpty)
        #expect(copy.id != target.id)
        #expect(LibraryStore.backlinks(to: target, in: context).map(\.id) == [origin.id])
        #expect(LibraryStore.backlinks(to: copy, in: context).isEmpty)
    }

    @Test func headingsBlocksAndEncodedIdentityKeepUTF16Locations() throws {
        let markdown = "# 书\n👩🏽‍💻前言\n\n## 雨夜\n她把门关上。 ^door\n\n```\n不存在。 ^fake\n```\n"
        let text = markdown as NSString
        #expect(LibraryDocumentLink.location(of: "雨夜", in: markdown) == text.range(of: "## 雨夜").location)
        #expect(LibraryDocumentLink.location(of: "^door", in: markdown) == text.range(of: "她把门关上。").location)
        #expect(LibraryDocumentLink.location(of: "^fake", in: markdown) == nil)
        let span = try #require(MarkdownXL.inlineSpans(in: "[[书#雨夜|往事]]").first)
        #expect(span.target == "书")
        #expect(span.fragment == "雨夜")
        let id = UUID(), project = UUID()
        let reference = UnifiedDocumentReference(kind: .librarySheet, documentID: id, projectID: project, anchor: "^门😀")
        #expect(UnifiedDocumentReference(url: reference.stableURL) == reference)
        #expect(LibraryDocumentLink(reference.stableURL).anchor == "^门😀")
        #expect(LibraryDocumentLink("#雨夜").title.isEmpty)
    }

    @Test func catalogSnapshotsIncludeMaterialsStayScopedAndUseLiveText() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let group = LibraryStore.createProject(title: "一部小说", in: context)
        let chapter = LibraryStore.createSheet(in: group, text: "# 第一章\n旧正文", in: context)
        let material = LibraryStore.createSheet(in: group, text: "# 人物\n作者设定", isMaterial: true, in: context)
        let other = LibraryStore.createProject(title: "其他项目", in: context)
        _ = LibraryStore.createSheet(in: other, text: "# 不能混入", in: context)
        try context.save()
        let live = "# 第一章\n尚未落盘的正文"
        let snapshots = try UnifiedDocumentCatalog.capture(in: context, projectID: group.id, liveTexts: [chapter.id: live])
        #expect(snapshots.count == 2)
        let captured = try #require(snapshots.first { $0.reference.documentID == chapter.id })
        #expect(captured.text == live)
        #expect(captured.sourceHash == LockedBundleStore.hash(live))
        #expect(captured.id.hasPrefix("librarySheet:"))
        #expect(captured.projectID == group.id)
        #expect(snapshots.first { $0.reference.documentID == material.id }?.isMaterial == true)
        #expect(chapter.text.contains("旧正文"))
        #expect(!context.hasChanges)
    }

    @Test func screenplaySnapshotsExposeEpisodeAndSceneWithoutCreatingState() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let project = StoryProject(title: "电影")
        context.insert(project)
        let episode = StoryEpisode(ordinal: 1, title: "第一幕", bodyText: "INT. ROOM - DAY\n\nShe opens the door.\n\nEXT. ROAD - NIGHT\n\nRain falls.")
        context.insert(episode)
        episode.project = project
        try context.save()
        let documents = try UnifiedDocumentCatalog.capture(in: context, projectID: project.id, includeScreenplayMaterials: false)
        #expect(documents.filter { $0.kind == .screenplayEpisode }.count == 1)
        #expect(documents.filter { $0.kind == .screenplayScene }.count == 2)
        #expect(Set(documents.map(\.id)).count == documents.count)
        let reviewDocuments = try UnifiedDocumentCatalog.capture(in: context, projectID: project.id,
            includeScreenplayMaterials: false, includeSceneSnapshots: false)
        #expect(reviewDocuments.map(\.kind) == [.screenplayEpisode])
        #expect(reviewDocuments.first?.text == episode.bodyText)
        #expect(try context.fetchCount(FetchDescriptor<ScreenplayWorkspaceState>()) == 0)
        #expect(!context.hasChanges)
    }

    @Test func explicitAssociationSharesReviewScopeButKeepsRealNavigationOwners() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let novel = LibraryStore.createProject(title: "小说项目", in: context)
        let manuscript = LibraryStore.createSheet(in: novel, text: "# 原著\n小说正文。", in: context)
        let screenplay = StoryProject(title: "影视改编")
        let unrelated = StoryProject(title: "无关剧本")
        context.insert(screenplay); context.insert(unrelated)
        screenplay.screenplayText = "INT. ROOM - DAY\n\n同一故事的剧本。"
        unrelated.screenplayText = "不得混入。"
        try context.save()
        let unlinked = try UnifiedDocumentCatalog.capture(in: context, projectID: novel.id, includeScreenplayMaterials: false)
        #expect(unlinked.map(\.reference.documentID) == [manuscript.id])

        try LibraryStore.associateScreenplay(novel, with: screenplay.id, in: context)
        #expect(context.hasChanges, "Association belongs to the form's existing save transaction.")
        try context.save()
        let linked = try UnifiedDocumentCatalog.capture(in: context, projectID: novel.id, includeScreenplayMaterials: false)
        #expect(Set(linked.map(\.reference.documentID)) == [manuscript.id, screenplay.id])
        #expect(linked.allSatisfy { $0.projectID == novel.id })
        #expect(linked.first { $0.kind == .screenplayEpisode }?.reference.projectID == screenplay.id)
        let reverse = try UnifiedDocumentCatalog.capture(in: context, projectID: screenplay.id, includeScreenplayMaterials: false)
        #expect(reverse.allSatisfy { $0.projectID == screenplay.id })
        #expect(reverse.first { $0.kind == .librarySheet }?.reference.projectID == novel.id)
        #expect(!context.hasChanges)
        #expect(throws: WorkbenchError.self) { try LibraryStore.associateScreenplay(novel, with: UUID(), in: context) }
        #expect(novel.screenplayProjectID == screenplay.id)
        try LibraryStore.associateScreenplay(novel, with: nil, in: context)
        #expect(try UnifiedDocumentCatalog.capture(in: context, projectID: novel.id, includeScreenplayMaterials: false).count == 1)
    }
}
