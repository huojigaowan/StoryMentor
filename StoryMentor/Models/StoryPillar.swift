import Foundation

/// 剧本的三大件：主题、人物、情节（《像导演一样编剧》）。先定主题，再围绕主题
/// 选人物，最后发展情节。资料库只有这三张固定表格；每张表仍存成一条资料的
/// 文字（「栏目：内容」逐行），所以版本、历史和导出照常读它。
nonisolated enum StoryPillar: String, CaseIterable, Identifiable, Sendable {
    case theme, character, plot

    var id: Self { self }

    /// The stored type of a table. Old entries of these types open as the table.
    var area: WorkshopArea {
        switch self {
        case .theme: .theme
        case .character: .characters
        case .plot: .structure
        }
    }

    init?(area: WorkshopArea) {
        guard let pillar = Self.allCases.first(where: { $0.area == area }) else { return nil }
        self = pillar
    }

    var title: String {
        switch self {
        case .theme: "主题"
        case .character: "人物"
        case .plot: "情节"
        }
    }

    /// 主题 and 情节 are one table for the whole story; 人物 is one per person.
    var isSingle: Bool { self != .character }

    var sections: [StoryFormSection] {
        switch self {
        case .theme: [
            .init(title: "主题", fields: [
                .init("主题", "一句完整的判断：冲突 + 结果（+ 人物）。如「过度的虚荣导致灾难」，不是「关于宽容」"),
            ]),
            .init(title: "来源", fields: [
                .init("题材与形式", "概念、你经历的事，还是他人经历的事（新闻、小说）；作品形式与篇幅"),
                .init("提炼过程", "概念 → 状态或结果 → 原因或障碍 → 人物；或：最打动我的人物是谁，想要什么、为什么、得到了吗、付出什么代价"),
            ]),
            .init(title: "思想包装", fields: [
                .init("真实具体的故事", "一个真实、具体、可信的故事"),
                .init("意义的增长点", "从这个故事里开掘出的意义"),
                .init("与时代的关联", "时代背景怎样影响人物命运和结局；没有时代背景可以不填"),
            ]),
            .init(title: "呈现", fields: [
                .init("怎样呈现", "观众在哪些情节和场面里自己看出主题，不让人物说出来"),
            ]),
        ]
        case .character: [
            .init(title: "三维度", fields: [
                .init("生理维度", "性别、长相、身高、肤色，有没有生理缺陷"),
                .init("社会维度", "家庭出身、教育背景、工作"),
                .init("心理维度", "内心、性格、情感，甚至潜意识"),
            ]),
            .init(title: "小传", fields: [
                .init("人物小传", "心中有数的来历；用电影化的方式交代"),
                .init("情感态度", "我喜欢、讨厌还是同情他；和他保持多远的情感距离"),
            ]),
            .init(title: "动机", fields: [
                .init("想要什么", "他想要什么"),
                .init("动机来源", "内部动机还是外部动机；是他自己有的，不是我给的"),
                .init("得不到会怎样", "得不到会有致命的影响吗（必须是肯定的）"),
            ]),
            .init(title: "行动", fields: [
                .init("怎样去实现", "他怎样去实现动机，怎样克服障碍"),
                .init("障碍", "遇到什么障碍"),
                .init("压力下的选择", "是不是只能这样做、必须这样做；退路都堵死了吗"),
            ]),
            .init(title: "弧光", fields: [
                .init("开头", "开头时他是什么样"),
                .init("结尾", "结尾时他是什么样；和开头对比"),
                .init("变化的层次", "变化怎样一步步铺垫出来，不从一个极端跳到另一个极端"),
                .init("最后得到了吗", "结果；巧合放在前面，结果要有必然性"),
            ]),
            .init(title: "观众", fields: [
                .init("观众的认同", "了解他 → 认可处境 → 理解选择 → 被命运感动"),
                .init("出场画面", "用画面、动作和无意之间的对白交代，不用字幕或旁白介绍"),
            ]),
        ]
        case .plot: [
            .init(title: "主线", fields: [
                .init("主动机线", "谁，克服什么障碍，追求什么；只有一条"),
            ]),
            .init(title: "拐点", fields: [
                .init("情节拐点", "平衡在哪里被打破；外力还是内力；出现在第一个 1/10"),
            ]),
            .init(title: "冲突", fields: [
                .init("压力下的选择", "每一个压力下的选择都是一个悬念"),
                .init("升级冲突", "性质和强度都超过压力下的选择；不要对人物太好"),
            ]),
            .init(title: "结构", fields: [
                .init("结构方式", "先还原成因果式线性结构，再决定是否倒叙、交织；为内容服务"),
                .init("叙述视角", "全知还是限制；限制视角不写人物不知道、没看到的"),
            ]),
            .init(title: "十分法", fields: (1...10).map { index in
                .init("\(index)/10", index == 1 ? "情节拐点" : index == 10 ? "高潮与结局" : "转折或小高潮", multiline: false)
            }),
            .init(title: "结局", fields: [
                .init("高潮与结局", "动机的结果，和主题呼应，有必然性；类型和风格"),
            ]),
            .init(title: "空间与瞬间", fields: [
                .init("核心空间", "人物一进入就进入最关键环节的空间或意象"),
                .init("决定性瞬间", "表现力最强、发现到转折的那一刻"),
            ]),
        ]
        }
    }

    var fields: [StoryFormField] { sections.flatMap(\.fields) }

    /// 写作前检查清单（结尾一节），每项都应能给出肯定、清晰的回答。
    var checks: [StoryCheck] {
        switch self {
        case .theme: [
            .init("先定主题", "先定主题，再定人物，最后定情节，没有「从故事到故事」", "第3讲"),
            .init("完整判断", "能写成一个完整陈述句：冲突 + 结果（+ 人物）", "第5讲"),
            .init("只有一个", "只有一个主题，集中、明确", "第5讲"),
            .init("现实可能", "现实中可能吗", "第6讲"),
            .init("普遍性", "有普遍性或代表性吗", "第6讲"),
            .init("自己相信", "我自己相信吗", "第6讲"),
            .init("观众相信", "怎样让观众也相信", "第6讲"),
            .init("不浮于表面", "能给观众启发吗？有没有浮于表面", "第6、18讲"),
            .init("不说出来", "主题靠情节和场面呈现，没有人物直接说出来", "第5讲"),
            .init("增长点", "故事真实、具体，找到了意义的增长点", "第17讲"),
            .init("时代决定结局", "如果有时代背景，它影响了人物命运和结局", "第17、18讲"),
        ]
        case .character: [
            .init("三维度", "生理、社会、心理三个维度都清楚，有人物小传", "第7、18讲"),
            .init("情感态度", "对主人公有明确的情感态度，没有完全讨厌他；情感距离合适", "第18讲"),
            .init("内部动机", "他想要什么？动机来自他自己，最好是内部动机", "第12、13、18讲"),
            .init("致命影响", "得不到会有致命影响吗", "第12讲"),
            .init("主动型", "他是主动型人物，有行动能力", "第10讲"),
            .init("退路堵死", "在压力下，他是不是只能这样做、必须这样做？退路都堵死了吗", "第11、12讲"),
            .init("有弧光", "开头和结尾对比，有弧光吗？变化是一步步铺垫出来的吗", "第9讲"),
            .init("观众认同", "观众会认同他吗（了解 → 认可处境 → 理解选择）", "第11讲"),
            .init("视觉化", "人物信息用画面和动作交代，没有用字幕或旁白介绍", "第7讲"),
            .init("改编重定位", "改编时：人物有没有大胆而合理的重新定位", "第20讲"),
        ]
        case .plot: [
            .init("有障碍", "情节 = 人物克服障碍追求动机，障碍有难度，能反过来作用于人物", "第13讲"),
            .init("拐点清晰", "情节拐点（平衡被打破）清晰、出现得早，在第一个 1/10 处", "第14、16讲"),
            .init("压力与升级", "有压力下的选择，必要时还有升级冲突", "第15讲"),
            .init("能还原线性", "结构为内容服务；能还原成因果式线性结构", "第16讲"),
            .init("视角守限", "叙述视角选定了；如果是限制视角，守住了限度", "第16讲"),
            .init("十分法", "按十分法安排节奏，每个 1/10 都有转折或小高潮", "第16讲"),
            .init("证明主题", "每个人物、每条线、每个情节点都在证明主题", "第16讲"),
            .init("结局必然", "高潮和结局是动机的结果，和主题呼应，有必然性", "第12、18讲"),
            .init("一条动机线", "只有一条主动机线，没有多个故事挤在一部片里", "第24讲"),
            .init("核心空间", "有一个有爆发力的核心空间或意象", "第21讲"),
            .init("决定性瞬间", "抓住了决定性瞬间，也就是关键的那一次「发现到转折」", "第22讲"),
            .init("肌肉和血管", "骨架之外加了细节，也就是「肌肉和血管」", "第18讲"),
        ]
        }
    }

    var question: String {
        switch self {
        case .theme: "这个故事要证明什么判断？冲突是什么，结果是什么？"
        case .character: "这是一个什么样的人？他想要什么，得不到会怎样，在压力下怎样选择，最后变成什么样？"
        case .plot: "人物怎样克服障碍追求动机：拐点在哪里，怎样升级，高潮和结局怎样证明主题？"
        }
    }
}

nonisolated struct StoryFormSection: Identifiable, Sendable {
    let title: String
    let fields: [StoryFormField]
    var id: String { title }
}

nonisolated struct StoryFormField: Identifiable, Sendable {
    let label: String
    let prompt: String
    var multiline = true
    var id: String { label }

    init(_ label: String, _ prompt: String, multiline: Bool = true) {
        self.label = label
        self.prompt = prompt
        self.multiline = multiline
    }
}

/// One line of 写作前检查清单: a short name to tick, the full question, the lecture.
nonisolated struct StoryCheck: Identifiable, Sendable {
    let label: String
    let detail: String
    let lecture: String
    var id: String { label }

    init(_ label: String, _ detail: String, _ lecture: String) {
        self.label = label
        self.detail = detail
        self.lecture = lecture
    }
}

/// A table's values, read from and written back to the entry's text.
nonisolated struct StoryForm: Equatable, Sendable {
    static let checkedLabel = "已核对"
    /// Text written before the tables, or that no column claims: kept, shown, never dropped.
    static let remainderLabel = "原资料"

    var values: [String: String] = [:]
    var checked: [String] = []
    var remainder = ""

    subscript(label: String) -> String {
        get { values[label] ?? "" }
        set { values[label] = newValue }
    }

    var isEmpty: Bool {
        values.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && checked.isEmpty && !hasRemainder
    }

    var hasRemainder: Bool { !remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func hasEmptyField(of pillar: StoryPillar) -> Bool {
        pillar.fields.contains { self[$0.label].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Lines that start with a column name and a colon begin that column; the
    /// lines after it, until the next column, are its value. What comes before
    /// any column (an old entry's free text) is the remainder.
    static func parse(_ text: String, as pillar: StoryPillar) -> StoryForm {
        let labels = Set(pillar.fields.map(\.label) + [checkedLabel, remainderLabel])
        var form = StoryForm()
        var current: String?
        var lines: [String: [String]] = [:]
        var loose: [String] = []
        for line in text.components(separatedBy: "\n") {
            if let (label, rest) = column(in: line), labels.contains(label) {
                current = label
                lines[label, default: []].append(rest)
            } else if let current {
                lines[current, default: []].append(line)
            } else {
                loose.append(line)
            }
        }
        func joined(_ parts: [String]) -> String {
            parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (label, parts) in lines {
            switch label {
            case checkedLabel:
                form.checked = joined(parts).components(separatedBy: CharacterSet(charactersIn: "、，,\n"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            case remainderLabel: break
            default: form.values[label] = joined(parts)
            }
        }
        form.remainder = joined([joined(loose), joined(lines[remainderLabel] ?? [])].filter { !$0.isEmpty })
        return form
    }

    /// The table as text: filled columns in the table's order, the ticks,
    /// then whatever has not been put into a column yet.
    func render(as pillar: StoryPillar) -> String {
        var lines: [String] = []
        for field in pillar.fields {
            let value = self[field.label].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { lines.append(field.label + "：" + value) }
        }
        if !checked.isEmpty { lines.append(Self.checkedLabel + "：" + checked.joined(separator: "、")) }
        if hasRemainder {
            lines.append(Self.remainderLabel + "：")
            lines.append(remainder.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return lines.joined(separator: "\n")
    }

    /// `label：rest` (full-width or ASCII colon) at the start of a line.
    private static func column(in line: String) -> (String, String)? {
        guard let colon = line.firstIndex(where: { $0 == "：" || $0 == ":" }) else { return nil }
        let label = line[..<colon].trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty, label.count <= 12 else { return nil }
        return (label, String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
    }
}

extension StoryForm {
    /// The columns whose values differ between two versions of a table.
    static func changedLabels(from base: String, to candidate: String, as pillar: StoryPillar) -> Set<String> {
        let old = parse(base, as: pillar), new = parse(candidate, as: pillar)
        var labels = Set(pillar.fields.map(\.label).filter { old[$0] != new[$0] })
        if old.checked != new.checked { labels.insert(checkedLabel) }
        if old.remainder != new.remainder { labels.insert(remainderLabel) }
        return labels
    }
}
