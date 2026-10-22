import Testing
@testable import StoryMentor

@MainActor
struct EpisodeMarkerSplitterTests {
    @Test func markdownWrappedEpisodeTitlesSplitAndKeepOriginalBodyLines() {
        let source = """
        前言
        # **第1集**
        第一集正文。
        ## __第2集__
        第二集正文。
        """

        let parts = EpisodeMarkerSplitter.split(source)

        #expect(parts?.map(\.ordinal) == [1, 2])
        #expect(parts?.first?.body.hasPrefix("前言\n# **第1集**\n") == true)
        #expect(parts?.last?.body.hasPrefix("## __第2集__\n") == true)
        #expect(parts?.first?.body.contains("第二集正文") == false)
        #expect(parts?.last?.body.contains("第二集正文") == true)
    }

    @Test func markdownWrapperCanContainTheExistingEpisodeSubtitle() {
        let source = "**第1集：《雪夜》**\n\n第一集。\n__第2集：《回声》__\n\n第二集。"

        let parts = EpisodeMarkerSplitter.split(source)

        #expect(parts?.map(\.ordinal) == [1, 2])
        #expect(parts?.map(\.sourceFileName) == ["第01集.fountain", "第02集.fountain"])
    }

    @Test func inlineOrSentenceMentionsDoNotBecomeMarkdownEpisodeMarkers() {
        let source = "一句话第一集：摘要\n动作 **第2集** 仍在本场。\n"

        #expect(EpisodeMarkerSplitter.split(source) == nil)
    }

    @Test func renumberUsesAppearanceOrderAndPreservesEveryEpisodeBody() {
        let source = """
        ## 第10集
        十集正文。
        第3集
        三集正文。
        **第10集**
        重复编号正文。
        __第2集__
        二集正文。
        """

        let original = EpisodeMarkerSplitter.split(source)
        let renumbered = original?.enumerated().map {
            EpisodeMarkerSplitter.renumber($0.element, ordinal: $0.offset + 1)
        }

        #expect(original?.map(\.ordinal) == [10, 3, 10, 2])
        #expect(renumbered?.map(\.ordinal) == [1, 2, 3, 4])
        #expect(renumbered?.map(\.title) == ["第1集", "第2集", "第3集", "第4集"])
        #expect(renumbered?.map(\.sourceFileName) == [
            "第01集.fountain", "第02集.fountain", "第03集.fountain", "第04集.fountain"
        ])
        #expect(renumbered?.map(\.body).joined().contains("十集正文。") == true)
        #expect(renumbered?.map(\.body).joined().contains("三集正文。") == true)
        #expect(renumbered?.map(\.body).joined().contains("重复编号正文。") == true)
        #expect(renumbered?.map(\.body).joined().contains("二集正文。") == true)
        #expect(renumbered?.first?.body.hasPrefix("## 第1集\n") == true)
        #expect(renumbered?[2].body.hasPrefix("**第3集**\n") == true)
        #expect(renumbered?.last?.body.hasPrefix("__第4集__\n") == true)
    }

    @Test func bareMarkdownWrapperIsRecognizedAndSinglePartRenumbersOnlyWithExplicitConversion() {
        let parts = EpisodeMarkerSplitter.split("**第一集**\n\n甲\n**第二集**\n\n乙\n")
        #expect(parts?.map(\.ordinal) == [1, 2])
        #expect(parts?.first?.body.hasPrefix("**第一集**\n") == true)

        let source = "**第10集**\n\n独集正文。"
        let single = ScriptIntake.analyze(fileName: "single.md", text: source)
        #expect(single.parts.map(\.ordinal) == [1])
        #expect(single.parts[0].body == source)
        #expect(single.text == source)
        let converted = ScriptIntake.analyze(fileName: "single.md", text: source, cleaningSymbols: true)
        #expect(converted.parts[0].body.hasPrefix("**第1集**\n"))
        #expect(converted.text.hasPrefix("**第1集**\n"))
    }
}
