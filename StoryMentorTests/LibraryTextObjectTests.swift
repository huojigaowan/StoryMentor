import Foundation
import Testing
@testable import StoryMentor

struct LibraryTextObjectTests {
    @Test func objectRangesUseOriginalUTF16AndPreserveExactSource() throws {
        let source = "雨夜👩🏽‍💻 [官网](https://example.com/故事_(一))，![封面](attachment:123)，[^补充说明] 和 [[人物#过去|她]]。"
        let text = source as NSString
        let objects = LibraryTextObject.objects(in: text)
        #expect(objects.map(\.kind) == [.link, .image, .footnote, .wikiLink])
        #expect(objects[0].range.location == ("雨夜👩🏽‍💻 " as NSString).length)
        #expect(objects[0].destination == "https://example.com/故事_(一)")
        #expect(objects[3].destination == "人物#过去")
        #expect(objects[3].label == "她")
        for object in objects {
            #expect(text.substring(with: object.range) == object.source)
        }
    }

    @Test func changedLinksAndImagesRoundTripBracketsBackslashesAndEmoji() throws {
        for kind in [LibraryTextObject.Kind.link, .image] {
            let draft = LibraryTextObject(kind: kind, label: #"她的 [笔记] \ 续篇👩🏽‍💻"#,
                                          destination: #"https://example.com/章节_(一)/[来源]?path=\稿件"#)
            let parsed = try #require(LibraryTextObject.objects(in: draft.markdown).first)
            #expect(parsed.kind == kind)
            #expect(parsed.label == draft.label)
            #expect(parsed.destination == draft.destination)
            #expect(parsed.range.length == (draft.markdown as NSString).length)
        }
    }

    @Test func addressesWithSpacesAreWrittenBetweenAngleBrackets() throws {
        let draft = LibraryTextObject(kind: .link, label: "带空格", destination: "file:///Users/a b/c.md")
        #expect(draft.markdown == "[带空格](<file:///Users/a b/c.md>)")
        #expect(try #require(LibraryTextObject.objects(in: draft.markdown).first).destination == draft.destination)
    }

    @Test func wikiLinksKeepEscapedPipeAndHeadingTargets() throws {
        let draft = LibraryTextObject(kind: .wikiLink, label: #"名字 | [别名] 👨‍👩‍👧"#,
                                      destination: #"人物\资料|旧稿#过去"#)
        let parsed = try #require(LibraryTextObject.objects(in: draft.markdown).first)
        #expect(parsed.label == draft.label)
        #expect(parsed.destination == draft.destination)
        let implicit = LibraryTextObject(kind: .wikiLink, label: "林舟", destination: "林舟")
        #expect(implicit.markdown == "[[林舟]]")
    }

    @Test func footnotePreservesMultilineTextAndLiteralBreakTags() throws {
        let content = "第一行：中文 ] [ 和 \\。\n第二行👨‍👩‍👧：<br>、<br/>、<br /> 是字面内容。\n"
        let draft = LibraryTextObject(kind: .footnote, label: content)
        #expect(!draft.markdown.contains("\n"))
        let parsed = try #require(LibraryTextObject.objects(in: draft.markdown).first)
        #expect(parsed.label == content)
        #expect(parsed.range.length == (draft.markdown as NSString).length)
        #expect(LibraryTextObject.objects(in: "[^]").first?.label == "")
    }

    @Test func parsingSkipsFencesInlineCodeAndCommentsButAllowsEmphasizedLinks() {
        let source = """
        ```md
        [代码](https://hidden.example)
        | 标题 |
        | --- |
        ```
        ``[^代码行]
        %% ![注释图片](hidden)
        `[[代码双链]]` ++[注释链接](hidden)++ **[可见链接](visible)** [^保留]
        """
        let objects = LibraryTextObject.objects(in: source)
        #expect(objects.map(\.kind) == [.link, .footnote])
        #expect(objects.map(\.label) == ["可见链接", "保留"])
    }

    @Test func parserRespectsCustomCommentAndCodeMarks() {
        var custom = LibraryMarkupSet.markdownXL
        custom.tags[.comment] = ["&&"]
        custom.tags[.code] = ["@@"]
        custom.tags[.commentBlock] = [";;"]
        let source = ";; [隐藏](x)\n@@[^隐藏]@@ &&[[隐藏]]&& [显示](y)"
        let objects = LibraryTextObject.objects(in: source as NSString, markup: .init(custom))
        #expect(objects.map(\.label) == ["显示"])
    }

    @Test func validTableReadsCellsAlignmentAndOriginalLineRanges() throws {
        let source = "前文👩🏽‍💻\r\n| 名字 | 备注 |\r\n| :--- | ---: |\r\n| 林舟 | 门\\|窗 |\r\n后文"
        let objects = LibraryTextObject.objects(in: source)
        let table = try #require(objects.first)
        #expect(objects.count == 1)
        #expect(table.kind == .table)
        #expect(table.rows == [["名字", "备注"], ["林舟", "门|窗"]])
        #expect(table.alignments == [.left, .right])
        #expect(table.rowRanges.count == 3)
        #expect(table.rowRanges.map { (source as NSString).substring(with: $0) } == [
            "| 名字 | 备注 |", "| :--- | ---: |", "| 林舟 | 门\\|窗 |",
        ])
        #expect(!table.source.hasSuffix("\n"))
        #expect((source as NSString).substring(with: table.range) == table.source)
    }

    @Test func tableEditsRoundTripPipesMultilineCellsAndRaggedRowsWithoutDroppingText() throws {
        let draft = LibraryTextObject(kind: .table,
                                      rows: [["名字", "备注"], ["林舟", "窗|门\\\n😀<br>"], ["孤行"], ["一", "二", "多的一列"]],
                                      alignments: [.center, .right])
        let parsed = try #require(LibraryTextObject.objects(in: draft.markdown).first)
        #expect(parsed.rows == [["名字", "备注", ""], ["林舟", "窗|门\\\n😀<br>", ""],
                                ["孤行", "", ""], ["一", "二", "多的一列"]])
        #expect(parsed.alignments == [.center, .right, .unspecified])
        #expect(parsed.markdown == draft.markdown)
    }

    @Test func malformedPipeRowsStayOrdinaryTextAndDoNotSwallowLaterObjects() {
        for source in ["| 一 | 二 |\n| --- |", "| 标题 |\n| ::--- |", "| 这只是 | 普通行 |\n\n[链接](地址)"] {
            #expect(!LibraryTextObject.objects(in: source).contains { $0.kind == .table })
        }
        #expect(LibraryTextObject.objects(in: "| 普通 |\n\n[链接](地址)").map(\.kind) == [.link])
        // GFM takes a delimiter of one dash or more.
        #expect(LibraryTextObject.objects(in: "| 标题 |\n| -- |").map(\.kind) == [.table])
    }

    @Test func cellsPastTheColumnsAreKeptForEditing() throws {
        let table = try #require(LibraryTextObject.objects(in: "| a | b |\n|---|---|\n| 1 | 2 | 3 |").first)
        #expect(table.rows == [["a", "b", ""], ["1", "2", "3"]])
        #expect(table.writtenRows == table.rows)
    }

    @Test func localQueryReturnsWholeTableAndStopsAtSurroundingProse() throws {
        let source = ("前言\n| 名字 | 备注 |\n| --- | --- |\n| 林舟 | 描述 |\n| 他 | 其他 |\n后文 [后](网址)") as NSString
        let cell = source.range(of: "描述")
        let local = LibraryTextObject.objects(in: source, range: cell)
        let table = try #require(local.first)
        #expect(local.count == 1)
        #expect(table.rows.count == 3)
        #expect(table.source.hasPrefix("| 名字 |"))
        #expect(table.source.hasSuffix("| 他 | 其他 |"))
        #expect(table.rowRanges.count == 4)
        #expect(LibraryTextObject.objects(in: source, range: source.range(of: "后文")).isEmpty)
        #expect(LibraryTextObject.objects(in: source, range: NSRange(location: NSNotFound, length: 0)).isEmpty)
        // Rows hold a pipe: words right under a table are a paragraph, but
        // a line with a pipe goes on with the table.
        let piped = ("| 名字 | 备注 |\n| --- | --- |\n| 林舟 | 描述 |\n后文 | 续") as NSString
        #expect(LibraryTextObject.objects(in: piped).first?.rows.last == ["后文", "续"])
    }

    @Test func localQueryReadsTheFenceAboveAndUTF16Boundaries() {
        let source = "开始\n```\n[^隐藏]\n```\n👩🏽‍💻 [显示](地址)" as NSString
        #expect(LibraryTextObject.objects(in: source, range: source.range(of: "隐藏")).isEmpty)
        let visible = source.range(of: "显示")
        #expect(LibraryTextObject.objects(in: source, range: visible).map(\.label) == ["显示"])
        let caret = NSRange(location: visible.location, length: 0)
        #expect(LibraryTextObject.objects(in: source, range: caret).map(\.label) == ["显示"])
    }

    @Test func escapedObjectStartsAndIncompleteSyntaxAreNotObjects() {
        let source = #"\[不是链接](地址) !\[不是图片](地址) \[[不是双链]] [未完成](地址 [^未完成"#
        #expect(LibraryTextObject.objects(in: source).isEmpty)
    }

    @Test func decodingIsSinglePassAndPreservesUnknownEscapes() {
        #expect(LibraryTextObject.decodeInlineText(#"\<br><br>\\<br>\folder"#) == "<br>\n\\\n\\folder")
        #expect(LibraryTextObject.decodeDestination(#"https://a/\(b\)/\folder"#) == #"https://a/(b)/\folder"#)
        #expect(LibraryTextObject.decodeDestination("https://a/<br>") == "https://a/<br>")
    }

    @Test func markdownParserAgreesWithObjectRangesAndDecodedProperties() throws {
        let link = LibraryTextObject(kind: .link, label: "[显示]😀", destination: #"https://a/章节_(一)/\文"#)
        let wiki = LibraryTextObject(kind: .wikiLink, label: "显示", destination: "名字|旧稿#小节")
        let note = LibraryTextObject(kind: .footnote, label: "第一行]\n第二行<br>")
        let source = [link.markdown, wiki.markdown, note.markdown, "[^]"].joined(separator: " ")
        let objects = LibraryTextObject.objects(in: source)
        let spans = MarkdownXL.inlineSpans(in: source)
        #expect(spans.map(\.range) == objects.map(\.range))
        #expect(spans[0].target == link.destination)
        #expect(spans[1].target == "名字|旧稿")
        #expect(spans[2].target == note.label)
        #expect(spans[3].target == "")
        #expect(MarkdownXL.links(in: source).addresses == [link.destination])
        #expect(MarkdownXL.links(in: source).sheets == ["名字|旧稿"])
        #expect(MarkdownXL.plainInline(link.markdown) == link.label)
    }

    @Test func plainTableAndCodePreserveEscapedPipesLiteralBreaksAndUnknownEscapes() {
        let table = LibraryTextObject(kind: .table, rows: [["列"], ["门|窗\\folder\n字面<br>"]])
        let text = table.markdown as NSString
        let lines = MarkdownXL.blocks(in: text).map { MarkdownXL.plainContent(of: $0, in: text) }
        #expect(lines == ["列", "", "门|窗\\folder\n字面<br>"])
        #expect(MarkdownXL.plainInline(#"`<br>\*字面\*`"#) == #"<br>\*字面\*"#)
    }
}
