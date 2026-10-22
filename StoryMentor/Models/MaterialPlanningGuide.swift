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

nonisolated struct MaterialPlanningModule: Identifiable {
    let title: String
    let fields: [String]
    var id: String { title }
    var template: String { fields.map { $0 + "：" }.joined(separator: "\n") }
}

nonisolated extension WorkshopArea {
    var planningModules: [MaterialPlanningModule] {
        if self == .characters {
            return [
                .init(title: "身份与外在表现", fields: ["姓名、别名与身份事实", "外貌、习惯与说话方式"]),
                .init(title: "经历与当前生活", fields: ["重要过去与成长经历", "职业生活", "个人生活", "私密生活"]),
                .init(title: "欲望与内在矛盾", fields: ["外在欲望与动机", "内在需要", "误信、弱点与美德", "不能失去的东西与行为边界"]),
                .init(title: "行动与人物弧光", fields: ["起点信念", "第一次挑战", "旧方法的代价", "决定性选择（关联事件或分场）", "最终状态（成长、坚守、堕落或未变）"]),
                .init(title: "人物关系", fields: ["关联人物与关系", "关系中的期待、权力与依赖"])
            ]
        }
        return [.init(title: title + "的规划要点", fields: templateFields)]
    }

    var planningReviewInstruction: String {
        if let pillar { return pillar.reviewInstruction }
        return """
        只读检查这条「\(title)」与已提供资料的衔接，proposal 必须为 null。
        引用具体标题及原句，检查适用于本条的动机、因果、压力下的选择、人物变化、事实时间与知情顺序、伏笔回收或场景前后变化。
        区分明确矛盾、需要作者决定、材料不足无法判断。未填可选字段不等于缺陷，不要求所有人物成长或顿悟，不强套三幕、页码、集数。
        给出最多五项有依据的发现及各自可选下一步。发现新的差异和视角，但不要替作者补成已定事实。
        """
    }
}
