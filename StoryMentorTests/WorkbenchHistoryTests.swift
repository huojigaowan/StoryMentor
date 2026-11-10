import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkbenchHistoryTests {
    @Test func titledChineseEpisodesSplitWithoutRewriting() {
        let source = "第一集:《雪地诈尸,请君入瓮》\n△原文1\n(第一集完)\n第二集：《假账钓鱼》\n△原文2"
        let parts = EpisodeMarkerSplitter.split(source)
        #expect(parts?.count == 2)
        #expect(parts?.map(\.body).joined() == source)
        #expect(EpisodeMarkerSplitter.split("第1集决赛\n第一集：《有书名号》\n正文") == nil)
    }
}
