import Testing
@testable import StoryMentor

struct FountainSmokeTests {
    @Test func interiorDayHeadingIsSceneHeading() {
        let paragraphs = FountainParser.paragraphs(in: "内. 房间 - 日\n")
        let content = paragraphs.filter { !$0.trimmedText.isEmpty }
        #expect(content.count == 1)
        #expect(content.first?.inferredType == .sceneHeading)
        #expect(content.first?.trimmedText == "内. 房间 - 日")
    }

    @Test func narrativeSentenceAfterSpeechIsAction() {
        let text = """
        沈清晏
        七年前，我倾尽家财。
        车帘落下前，安若初靠在顾珩怀里，回头投来一记轻蔑冷笑。
        """
        let parsed = FountainParser.paragraphs(in: text)
        #expect(parsed.first { $0.trimmedText == "沈清晏" }?.inferredType == .character)
        #expect(parsed.first { $0.trimmedText.hasPrefix("七年前") }?.inferredType == .dialogue)
        #expect(parsed.first { $0.trimmedText.hasPrefix("车帘落下前") }?.inferredType == .action)
        let shortSpeech = FountainParser.paragraphs(in: "顾珩\n你终于来了。\n")
        #expect(shortSpeech.last { !$0.trimmedText.isEmpty }?.inferredType == .dialogue)
    }

    @Test func ghostShowsTheRestOfTheHighlightedSuggestion() {
        #expect(ScreenplaySmartType.ghost(for: "沈清晏", typed: "沈") == "清晏")
        #expect(ScreenplaySmartType.ghost(for: "沈清", typed: "沈清") == "")
        let heading = ScreenplaySmartType.context(baseType: .sceneHeading, line: "内. 屋")
        #expect(heading?.kind == .location)
        #expect(heading?.typed == "屋")
    }

    @Test func plainSentenceStaysAction() {
        let paragraphs = FountainParser.paragraphs(in: "角色A走进地点X。\n")
        let content = paragraphs.filter { !$0.trimmedText.isEmpty }
        #expect(content.first?.inferredType == .action)
    }
}
