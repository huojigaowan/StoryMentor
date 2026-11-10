import Foundation
import Testing
@testable import StoryMentor

/// 作品框架: read only from the author's own words, summarized in a few words.
@MainActor
struct ScreenplayFlowTests {
    // MARK: 作品框架

    @Test func theFrameIsReadFromTheAuthorsOwnWords() {
        #expect(WorkFrame.episodeCount(in: "一共40集，每集375–500字") == 40)
        #expect(WorkFrame.episodeCount(in: "全剧 24 集") == 24)
        #expect(WorkFrame.episodeCount(in: "第3集她回来了") == nil)
        let length = WorkFrame.length(in: "每集375-500字")
        #expect(length?.unit == .characters)
        #expect(length?.low == 375)
        #expect(length?.high == 500)
        #expect(WorkFrame.length(in: "每集 2 分钟")?.unit == .minutes)
        #expect(WorkFrame.length(in: "第3页写着") == nil)

        let read = WorkFrame.suggestion(from: [
            (title: "类型", text: "古代传奇人生，大男主，权谋\n一共40集，每集375-500字"),
            (title: "时代背景", text: "大雍王朝末年"),
            (title: "人物", text: "沈砚：想夺回家业")])
        #expect(read?.genre == "古代传奇人生，大男主，权谋")
        #expect(read?.world == "大雍王朝末年")
        #expect(read?.episodeCount == 40)
        #expect(read?.target == 375...500)
        // Nothing the cards say about the frame: nothing is suggested.
        #expect(WorkFrame.suggestion(from: [(title: "人物", text: "沈砚：想夺回家业")]) == nil)
    }

    @Test func theFrameSaysWhatItHoldsInAFewWords() throws {
        let frame = WorkFrame(genre: "古代传奇", episodeCount: 40, lengthMin: 500, lengthMax: 375)
        #expect(frame.target == 375...500)
        #expect(frame.lengthLabel == "375–500 字")
        #expect(frame.summary == "古代传奇 · 40 集 · 每集 375–500 字")
        #expect(frame.materialText == "类型与基调：古代传奇\n集数：40 集\n每集篇幅：375–500 字")
        #expect(WorkFrame(lengthMax: 90).target == 90...90)
        #expect(WorkFrame().isEmpty)
        #expect(!WorkFrame(episodeCount: 3).hasGenre)
        // A frame file written by another version still reads.
        let partial = try JSONDecoder().decode(WorkFrame.self, from: Data(#"{"genre":"悬疑","later":true}"#.utf8))
        #expect(partial.genre == "悬疑")
        #expect(partial.unit == .characters)
        #expect(partial.skipped.isEmpty)
    }
}
