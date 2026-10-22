import Foundation
import SwiftData
import Testing
@testable import StoryMentor

struct LibraryGraphTitleTests {
    @Test func labelsUseTheFirstSentenceWithoutMarkdownOrBodyText() {
        #expect(LibraryGraphIndex.nodeTitle(from: "\n## **第一章** 雨夜\n这里是正文。") == "第一章 雨夜")
        #expect(LibraryGraphIndex.nodeTitle(from: "她终于回来了。第二句不应显示。\n下一段。") == "她终于回来了。")
        #expect(LibraryGraphIndex.nodeTitle(from: "怎么开始？先写第一幕。") == "怎么开始？")
        #expect(LibraryGraphIndex.nodeTitle(from: "Version 3.14 is ready. More details follow.") == "Version 3.14 is ready.")
        #expect(LibraryGraphIndex.nodeTitle(from: "标题没有标点\n正文") == "标题没有标点")
        #expect(LibraryGraphIndex.nodeTitle(from: "\n\n") == "空白文稿")
    }

    @MainActor
    @Test func shorterGraphTitlesPreserveExistingLinksAndRefreshAfterEditing() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let group = LibraryStore.inbox(in: context)
        let target = LibraryStore.createSheet(in: group, text: "故事开始了。这里是后续说明。", in: context)
        let originalTitle = target.title
        let source = LibraryStore.createSheet(in: group, text: "# 参考\n[[\(originalTitle)]]", in: context)
        let index = LibraryGraphIndex()
        let graph = index.graph(of: [source, target], settings: LibraryGraphSettings())
        #expect(graph.nodes.first { $0.sheetID == target.id }?.title == "故事开始了。")
        let edge = try #require(graph.edges.first)
        #expect(graph.edges.count == 1)
        #expect(graph.nodes[edge.from].sheetID == source.id)
        #expect(graph.nodes[edge.to].sheetID == target.id)
        #expect(target.title == originalTitle)

        target.text = "故事结束了！下一段说明。"
        let updated = index.graph(of: [source, target], settings: LibraryGraphSettings())
        #expect(updated.nodes.first { $0.sheetID == target.id }?.title == "故事结束了！")
    }
}
