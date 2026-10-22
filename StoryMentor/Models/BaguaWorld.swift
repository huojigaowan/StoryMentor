import Foundation

// MARK: - 立世界（三才）

/// 三才：天时、地利、人事。时代与地域由作者在作品框架里写下，八卦只在作者给的框里取象落位，
/// 不替作者另立时代。每一条都可以改，改过的重推时原样留着。
nonisolated struct BaguaWorld: Codable, Sendable, Equatable {
    /// 天：这个时代此刻往哪边走，压在这件事上的大势
    var currents: String = ""
    /// 天：这件事的时限——到什么时候非了结不可
    var deadline: String = ""
    var currentsEdited: Bool? = nil
    /// 天：八折各对应故事里的一个时点
    var timeline: [BaguaTimePoint] = []
    /// 地：三到五处地点，各按一卦取象
    var places: [BaguaPlace] = []
    /// 地：落在各处的物件
    var props: [BaguaProp] = []
    /// 人：规矩——谁能做什么，违者付什么
    var rules: [BaguaWorldRule] = []
    /// 人：两方势力，本卦一方、错卦一方，立为对待
    var factions: [BaguaFaction] = []

    var isEmpty: Bool {
        currents.isEmpty && deadline.isEmpty && timeline.isEmpty && places.isEmpty
            && props.isEmpty && rules.isEmpty && factions.isEmpty
    }

    /// 作者改过的条目：重推时原样传回，让模型照着补其余
    var authorEdited: BaguaWorld {
        BaguaWorld(
            currents: currentsEdited == true ? currents : "",
            deadline: currentsEdited == true ? deadline : "",
            currentsEdited: currentsEdited,
            timeline: timeline.filter(\.isAuthorEdited),
            places: places.filter(\.isAuthorEdited),
            props: props.filter(\.isAuthorEdited),
            rules: rules.filter(\.isAuthorEdited),
            factions: factions.filter(\.isAuthorEdited)
        )
    }

    /// 给后面几道工序看的一段话
    var brief: String {
        var lines: [String] = []
        if !currents.isEmpty { lines.append("大势：\(currents)") }
        if !deadline.isEmpty { lines.append("时限：\(deadline)") }
        for point in timeline.sorted(by: { $0.foldIndex < $1.foldIndex }) where !point.moment.isEmpty {
            lines.append("第\(point.foldIndex)折之时：\(point.moment)")
        }
        for place in places {
            lines.append("地点·\(place.name)（\(place.trigramRaw)）：\(place.detail)")
        }
        for prop in props {
            lines.append("物件·\(prop.name)（在\(prop.place)）：\(prop.detail)")
        }
        for rule in rules {
            lines.append("规矩：\(rule.rule)；违者：\(rule.price)")
        }
        for faction in factions {
            lines.append("势力·\(faction.name)（\(faction.trigramRaw)）：\(faction.stance)")
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated extension BaguaWorld {
    enum CodingKeys: String, CodingKey {
        case currents, deadline, currentsEdited, timeline, places, props, rules, factions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currents = try c.decodeIfPresent(String.self, forKey: .currents) ?? ""
        deadline = try c.decodeIfPresent(String.self, forKey: .deadline) ?? ""
        currentsEdited = try c.decodeIfPresent(Bool.self, forKey: .currentsEdited)
        timeline = try c.decodeIfPresent([BaguaTimePoint].self, forKey: .timeline) ?? []
        places = try c.decodeIfPresent([BaguaPlace].self, forKey: .places) ?? []
        props = try c.decodeIfPresent([BaguaProp].self, forKey: .props) ?? []
        rules = try c.decodeIfPresent([BaguaWorldRule].self, forKey: .rules) ?? []
        factions = try c.decodeIfPresent([BaguaFaction].self, forKey: .factions) ?? []
    }
}

/// 天：某一折在故事里的时点
nonisolated struct BaguaTimePoint: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var foldIndex: Int
    /// 故事里的时候：「腊月二十三，小年夜」
    var moment: String
    var authorEdited: Bool? = nil

    var isAuthorEdited: Bool { authorEdited == true }
}

/// 地：一处地点，按一卦取象（艮为门阙径路，坎为沟渎隐伏……）
nonisolated struct BaguaPlace: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var trigramRaw: String
    /// 这里是什么样、谁常在、在这里会发生什么
    var detail: String
    var authorEdited: Bool? = nil

    var trigram: BaguaTrigram? { BaguaTrigram(rawValue: trigramRaw) }
    var isAuthorEdited: Bool { authorEdited == true }
}

/// 地：一件物件，落在某处
nonisolated struct BaguaProp: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    /// 放在哪处地点（地点名）
    var place: String
    /// 它是什么、谁想要、落到谁手里会怎样
    var detail: String
    var authorEdited: Bool? = nil

    var isAuthorEdited: Bool { authorEdited == true }
}

/// 人：一条规矩
nonisolated struct BaguaWorldRule: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// 谁能做什么，谁不能
    var rule: String
    /// 违者付什么
    var price: String
    var authorEdited: Bool? = nil

    var isAuthorEdited: Bool { authorEdited == true }
}

/// 人：一方势力。两方以本卦与错卦立为对待：错卦六爻皆反，是立场完全相反的一方
nonisolated struct BaguaFaction: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var trigramRaw: String
    /// 立场与所求
    var stance: String
    var authorEdited: Bool? = nil

    var isAuthorEdited: Bool { authorEdited == true }
}

// MARK: - 取象表

/// 两张静态取象表，给立世界与生旦谱作提示：
/// 说卦类象（地点与物件从这里取），父母六子（人物在家中的位分，可用可不用）。
nonisolated enum BaguaXiangLei {
    /// 《说卦传》类象，只取能落成地点、物件、营生的几样
    static func things(for trigram: BaguaTrigram) -> String {
        switch trigram {
        case .qian: return "为天、为圜、为君、为父、为玉、为金、为寒、为冰、为良马"
        case .kun: return "为地、为母、为布、为釜、为吝啬、为均、为大舆、为文、为众、为柄"
        case .zhen: return "为雷、为龙、为大涂、为长子、为决躁、为苍筤竹、为萑苇"
        case .xun: return "为木、为风、为长女、为绳直、为工、为白、为长、为高、为进退、为不果、为近利市三倍"
        case .kan: return "为水、为沟渎、为隐伏、为矫輮、为弓轮、为加忧、为心病、为月、为盗"
        case .li: return "为火、为日、为电、为中女、为甲胄、为戈兵"
        case .gen: return "为山、为径路、为小石、为门阙、为果蓏、为阍寺、为指、为狗、为鼠"
        case .dui: return "为泽、为少女、为巫、为口舌、为毁折、为附决、为妾、为羊"
        }
    }

    /// 《说卦传》：「乾，天也，故称乎父；坤，地也，故称乎母……」
    static func family(for trigram: BaguaTrigram) -> String {
        switch trigram {
        case .qian: return "父"
        case .kun: return "母"
        case .zhen: return "长男"
        case .xun: return "长女"
        case .kan: return "中男"
        case .li: return "中女"
        case .gen: return "少男"
        case .dui: return "少女"
        }
    }

    /// 八卦各一行，给模型照读
    static var table: [[String: String]] {
        BaguaZhouTian.order.map { trigram in
            [
                "trigramRaw": trigram.rawValue,
                "类象": things(for: trigram),
                "父母六子": family(for: trigram)
            ]
        }
    }
}

// MARK: - 详情栏里可改的字

nonisolated extension BaguaWorld {
    nonisolated enum Field: Sendable { case currents, deadline }

    subscript(field field: Field) -> String {
        get { field == .currents ? currents : deadline }
        set {
            if field == .currents { currents = newValue } else { deadline = newValue }
        }
    }
}

nonisolated extension BaguaPlace {
    nonisolated enum Field: Sendable { case name, detail }

    subscript(field field: Field) -> String {
        get { field == .name ? name : detail }
        set {
            if field == .name { name = newValue } else { detail = newValue }
        }
    }
}

nonisolated extension BaguaProp {
    nonisolated enum Field: Sendable { case name, place, detail }

    subscript(field field: Field) -> String {
        get {
            switch field {
            case .name: return name
            case .place: return place
            case .detail: return detail
            }
        }
        set {
            switch field {
            case .name: name = newValue
            case .place: place = newValue
            case .detail: detail = newValue
            }
        }
    }
}

nonisolated extension BaguaWorldRule {
    nonisolated enum Field: Sendable { case rule, price }

    subscript(field field: Field) -> String {
        get { field == .rule ? rule : price }
        set {
            if field == .rule { rule = newValue } else { price = newValue }
        }
    }
}

nonisolated extension BaguaFaction {
    nonisolated enum Field: Sendable { case name, stance }

    subscript(field field: Field) -> String {
        get { field == .name ? name : stance }
        set {
            if field == .name { name = newValue } else { stance = newValue }
        }
    }
}
