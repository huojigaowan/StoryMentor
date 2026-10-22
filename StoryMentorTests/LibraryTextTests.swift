import Foundation
import Testing
@testable import StoryMentor

struct LibraryTextTests {
    /// The sample sheet written in Ulysses during the hands-on review, as its
    /// editor held it; the escapes keep `::` and `++` from being marks.
    static let ulyssesSample = #"""
    # Ulysses 界面体验样稿（可删除）

    这是用于界面体验的独立样稿，不属于现有小说。

    ## 第一幕：雨夜

    她推开书店的门，听见雨落在旧招牌上。**重要线索**藏在一本蓝色封面的书里。

    - 场景：街角书店
    - 人物：林舟、店主

    > “你终于来了。”

    ## 第二幕：来信

    她打开信封，发现里面只有一句话。

    \::需要扩写人物反应\::

    \++这是一段创作备注。\++
    """#

    @Test(arguments: ["", "\n"])
    func countsMatchWhatUlyssesShowedForTheSameSheet(ending: String) {
        let counts = TextStatistics(markdown: Self.ulyssesSample + ending)
        #expect(counts.characters == 155)
        #expect(counts.charactersExcludingSpaces == 154)
        #expect(counts.words == 118)
        #expect(counts.sentences == 13)
        #expect(counts.paragraphs == 11)
        #expect(counts.lines == 20)
        #expect(counts.display(.pages) == 0.7.formatted(.number.precision(.fractionLength(1))))
        #expect((counts.wordsPerSentence * 10).rounded() == 91)
        #expect(counts.seconds(.slowReading) == 39)
        #expect(counts.seconds(.averageReading) == 29)
        #expect(counts.seconds(.fastReading) == 23)
        #expect(counts.seconds(.speaking) == 59)
        #expect(counts.display(.averageReading) == "29 秒")
    }

    @Test func titleAndExcerptReadAsTheSheetListShowsThem() {
        #expect(MarkdownXL.title(of: Self.ulyssesSample) == "Ulysses 界面体验样稿（可删除）")
        #expect(MarkdownXL.excerpt(of: Self.ulyssesSample) == "这是用于界面体验的独立样稿，不属于现有小说。 第一幕：雨夜 "
            + "她推开书店的门，听见雨落在旧招牌上。重要线索藏在一本蓝色封面的书里。 场景：街角书店 人物：林舟、店主 “你终于来了。” "
            + "第二幕：来信 她打开信封，发现里面只有一句话。 ::需要扩写人物反应:: ++这是一段创作备注。++")
        #expect(MarkdownXL.title(of: "\n%% 提纲\n---\n## **第一章** 雨夜\n正文") == "第一章 雨夜")
        #expect(MarkdownXL.title(of: "\n\n") == "")
    }

    @Test func commentsAndMarksAreNotCounted() {
        let counts = TextStatistics(markdown: "她来了。++这句不算。++\n%% 整行注释\n---\n**真的**来了")
        #expect(counts.paragraphs == 2)
        #expect(counts.characters == 4 + 4)
        #expect(counts.sentences == 2)
        #expect(TextStatistics(markdown: "") == TextStatistics())
        #expect(TextStatistics.sentenceCount("圆周率是 3.14 左右. 对吧?") == 2)
        #expect(TextStatistics.sentenceCount("“走吧。”他说") == 2)
        #expect(TextStatistics.duration(141) == "2 分钟 21 秒")
        #expect(TextStatistics.duration(3600) == "1 小时")
    }

    @Test func blocksFollowMarkdownXL() {
        let text = "# 一\n####### 七\n#标签开头\n- 父项\n  - 子项\n1. 第一\n- [x] 完成\n> 引用\n%% 注释\n```\n# 代码里\n```\n``行内代码\n***\n| a | b |\n| - | - |\n\n正文"
        let kinds = MarkdownXL.blocks(in: text).map(\.kind)
        #expect(kinds == [
            .heading(1), .paragraph, .paragraph, .unorderedList(level: 0), .unorderedList(level: 1),
            .orderedList(level: 0), .task(level: 0, done: true), .quote, .commentBlock, .codeFence, .code,
            .codeFence, .code, .divider, .tableRow, .tableRow, .blank, .paragraph,
        ])
        // As GFM reads them: a list's level is how deep it sits in other
        // lists, and a row of pipes is a table only above a delimiter row.
        #expect(MarkdownXL.blocks(in: "  - 子项").map(\.kind) == [.unorderedList(level: 0)])
        #expect(MarkdownXL.blocks(in: "| a | b |").map(\.kind) == [.paragraph])
        let quote = MarkdownXL.blocks(in: "> 引用")[0]
        #expect(quote.markerRange == NSRange(location: 0, length: 2))
        #expect(quote.contentRange == NSRange(location: 2, length: 2))
        #expect(MarkdownXL.blocks(in: "正文\n").map(\.kind) == [.paragraph, .blank])
    }

    @Test func inlineMarksAreFoundAndTakenOff() {
        let line = "**粗体** _重点_ ::突出:: ==高亮== ||修正|| ++注释++ `代码` [苹果](https://apple.com) [[林舟|那个人]] #线索 [^1]"
        let kinds = MarkdownXL.inlineSpans(in: line).map(\.kind)
        #expect(kinds == [.strong, .emphasis, .highlight, .highlight, .delete, .comment, .code, .link, .wikiLink, .tag,
                          .footnote])
        #expect(MarkdownXL.plainInline(line) == "粗体 重点 突出 高亮 修正  代码 苹果 那个人 #线索 ")
        #expect(MarkdownXL.plainInline("file_name_here 和 2 * 3 * 4") == "file_name_here 和 2 * 3 * 4")
        #expect(MarkdownXL.plainInline(#"\*不是重点\*"#) == "*不是重点*")
        #expect(MarkdownXL.inlineSpans(in: "** 不是粗体**").isEmpty)
        #expect(MarkdownXL.inlineSpans(in: "**外面 _里面_ 外面**").map(\.kind) == [.strong, .emphasis])
    }

    @Test func outlineLinksAndTagsComeFromTheText() {
        let text = "# 第一章\n\n她想起 [[林舟|那个人]] 和 [[林舟#过去]]，见 [官网](https://example.com)。#线索 #线索\n\n## 小节 #不是标题里的标签吗\n\n```\n#代码里\n```\n第 #3 场，#紧挨着"
        #expect(MarkdownXL.outline(of: text).map(\.title) == ["第一章", "小节 #不是标题里的标签吗"])
        #expect(MarkdownXL.outline(of: text).map(\.level) == [1, 2])
        let links = MarkdownXL.links(in: text)
        #expect(links.sheets == ["林舟", "林舟"])
        #expect(links.addresses == ["https://example.com"])
        #expect(MarkdownXL.tags(in: text) == ["线索", "不是标题里的标签吗"])
    }
}
