import Foundation

nonisolated extension ScreenplayStoryPlan {
    /// Explicitly requested; preserve every author's lane name and all placements.
    mutating func preparePlanningLanes() {
        let suggestions = [("beats", "结构节拍", 0), ("sequences", "序列", 1), ("scenes", "分场", 2)]
        for (id, title, indent) in suggestions {
            if let index = lanes.firstIndex(where: { $0.id == id }) {
                if ["大纲 1", "大纲 2", "大纲 3"].contains(lanes[index].title) {
                    lanes[index].title = title
                }
            } else if !lanes.contains(where: { $0.title == title }), lanes.count < ScreenplayOutlineLane.maximumCount {
                lanes.append(ScreenplayOutlineLane(id: id, title: title, indent: min(indent, (lanes.last?.indent ?? 0) + 1)))
            }
        }
    }
}
