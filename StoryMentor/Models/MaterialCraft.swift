import Foundation

/// What a 资料 entry of each type needs to be useful, said in a few lines.
/// These go with every 资料试写 request in place of looking anything up in
/// books: they always apply, and nothing here assumes a form or a length.
nonisolated extension WorkshopArea {
    var craftFocus: [String] {
        switch self {
        case .genre: [
            "先写作品形式：游戏剧本、竖屏短剧、电影、剧集、动画、舞台剧……，它决定篇幅、节奏和写法，其他资料都以它为准。",
            "题材可以混合（如古装＋重生＋权谋），写清哪个为主、哪个为辅。",
            "写出这类作品的观众期待什么：哪些惯例要满足，哪里可以反套路。",
            "篇幅与节奏写具体：集数、每集时长或字数、反转出现的位置；作者没定的不要替他定。",
        ]
        case .premise: [
            "一句话里要有人、处境、阻力和代价，让人想知道接下来会怎样。",
            "处境要能持续逼出选择，而不是一次性的奇观。",
            "这个处境要撑得起整部作品，而不只是一个开头。",
        ]
        case .synopsis: [
            "按因果写：因为……所以……，不是事件的流水账。",
            "写出主角在关键处的选择，以及选择带来的后果。",
            "结尾要回应开头提出的问题。",
        ]
        case .theme: [
            "写成一个可以争论的问题，不是一句口号。",
            "不同人物各有自己的回答，并且互相冲突。",
            "主题靠人物的选择来检验，不靠台词说出来。",
        ]
        case .characters: [
            "想要的（外在目标）和需要的（内在缺口）分开写，二者最好互相拉扯。",
            "压力下的选择比自我介绍更能显出人物。",
            "给出说话方式的样本：用词、节奏、回避什么。",
            "写出他最不能失去的东西。",
        ]
        case .relationships: [
            "写清双方各自想从对方那里得到什么。",
            "权力怎么分配、谁依赖谁，会不会翻转。",
            "共同的过去里有一件没说开的事。",
        ]
        case .conflict: [
            "真正的困境是两个都想要的东西不能同时得到。",
            "每个选择都要付出具体的代价。",
            "阻力来自有自己理由的人，不只是坏运气。",
        ]
        case .world: [
            "环境要落到人身上：谁握有资源、谁说了算、普通人怎么过日子。",
            "写出违反规矩要付出的代价。",
            "只写能变成戏的具体细节，不写百科式背景。",
        ]
        case .rule: [
            "说清能做什么、不能做什么，以及要付出什么。",
            "写明例外和漏洞，它们往往就是戏。",
            "规则定下后，后面的情节都要守它。",
        ]
        case .location: [
            "空间怎样帮助或阻碍人物：出入口、遮挡、距离。",
            "一个能被记住的具体细节。",
            "这里发生过什么，人物对它有什么感情。",
        ]
        case .prop: [
            "来源、持有人和转手的顺序要清楚。",
            "它在哪一刻改变局面。",
            "它承载了什么信息或情感。",
        ]
        case .events: [
            "写清触发原因、谁作了选择、直接后果。",
            "后果要逼出下一步，而不是事情只是接着发生。",
            "时间先后不等于因果。",
        ]
        case .structure: [
            "结构模型只是检查工具：每个节拍都要对应实际事件。",
            "看清关键转折处人物发生了什么变化。",
            "可以不套模型，按作品的形式选合适的结构。",
        ]
        case .storyline: [
            "谁持续追求什么，起点和终点有什么不同。",
            "每个节点因果相连。",
            "写清它在哪里和其他故事线交汇。",
        ]
        case .ending: [
            "结局要逼出最后那个无法回避的选择。",
            "这个选择要回应主题问题。",
            "写出余波：之后的世界有什么不同。",
        ]
        case .timeline: [
            "只写实际发生的事实和先后。",
            "标出必须成立的先后关系。",
            "注意谁在什么时候知道了什么。",
        ]
        case .information: [
            "分开写真相、谁知道、观众何时知道。",
            "每一次披露都要改变局面。",
            "铺垫早于回收，并且有迹可循。",
        ]
        case .viewpoint: [
            "观众跟着谁看、能知道多少。",
            "视角的限制本身就能制造悬念。",
            "写清什么时候切换视角、为什么切换。",
        ]
        case .outline: [
            "这一集推进哪个问题，结尾留下什么悬念。",
            "写清这一集带来的变化：人物、关系或局面。",
            "和上下集的衔接要清楚。",
        ]
        case .scenes: [
            "开场的局面、人物想要什么、遇到什么阻力。",
            "结束时局面要变化，不能原地打转。",
            "用行动和对话的策略推进，不靠解释。",
        ]
        case .expression: [
            "人物想让对方做什么，以及为什么不能直说。",
            "潜台词靠动作、回避和话里有话来传达。",
            "每个人说话的方式要能区分开。",
        ]
        case .manuscript: []
        }
    }

    /// One-tap requests offered under the composer, most useful first.
    var quickAsks: [String] {
        switch self {
        case .genre: ["给我三种类型方向", "这类观众期待什么", "写清篇幅与节奏"]
        case .premise: ["给我三个不同方向", "哪里还不够抓人", "处境再尖锐一点"]
        case .synopsis: ["按因果重写一遍", "补上关键转折", "结尾回应开头了吗"]
        case .theme: ["改成一个可以争论的问题", "给出对立的立场", "用一次选择来检验它"]
        case .characters: ["给他一个两难", "写一段说话样本", "他最怕失去什么"]
        case .relationships: ["这段关系的暗流", "关系会怎样变化", "他们之间没说开的事"]
        case .conflict: ["变成真正的两难", "代价再具体一点", "给阻力一个理由"]
        case .world: ["让环境逼人做选择", "补三个日常细节", "谁握有资源"]
        case .rule: ["写清代价与例外", "这条规则会被怎么利用", "有没有自相矛盾"]
        case .location: ["补空间细节", "这里适合发生什么戏", "给它一段过去"]
        case .prop: ["理清来源与转手", "它在哪一刻改变局面", "它代表着什么"]
        case .events: ["补上因果链", "后果怎样逼出下一步", "谁在这里作了选择"]
        case .structure: ["对照事件排出节拍", "找出缺失或重复的节拍", "换一种更合适的结构"]
        case .storyline: ["写清起点与终点", "补中间的转折", "和其他线在哪里交汇"]
        case .ending: ["最后那个选择是什么", "回应主题了吗", "补上余波"]
        case .timeline: ["理成时间顺序", "检查先后矛盾", "标出关键时间点"]
        case .information: ["设计披露顺序", "补铺垫与回收", "谁知道多少"]
        case .viewpoint: ["用视角限制制造悬念", "写清切换规则", "观众比人物多知道什么"]
        case .outline: ["写清本集的变化", "设计结尾悬念", "和上下集怎样衔接"]
        case .scenes: ["写出场景前后的变化", "加一个阻力", "删掉解释性的部分"]
        case .expression: ["改成潜台词", "给出几种说法", "让说话方式更有区分"]
        case .manuscript: []
        }
    }

    /// The labelled lines of the template, without the trailing colon.
    var templateFields: [String] {
        template.split(separator: "\n").map {
            String($0).trimmingCharacters(in: CharacterSet(charactersIn: "：: ").union(.whitespaces))
        }.filter { !$0.isEmpty }
    }
}
