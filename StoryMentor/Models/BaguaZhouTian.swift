import Foundation

// MARK: - 五行生克

/// 京房八宫五行体系：乾兑金、震巽木、坎水、离火、艮坤土。
nonisolated enum BaguaWuXing: String, Codable, CaseIterable, Sendable {
    case jin = "金"
    case mu = "木"
    case shui = "水"
    case huo = "火"
    case tu = "土"

    /// 我生者（用神所生为泄，泄则有耗）
    var generates: BaguaWuXing {
        switch self {
        case .jin: return .shui
        case .shui: return .mu
        case .mu: return .huo
        case .huo: return .tu
        case .tu: return .jin
        }
    }

    /// 生我者（生用神者为原神，为助）
    var generatedBy: BaguaWuXing {
        switch self {
        case .shui: return .jin
        case .mu: return .shui
        case .huo: return .mu
        case .tu: return .huo
        case .jin: return .tu
        }
    }

    /// 我克者（用神克之为所制，可为我用）
    var overcomes: BaguaWuXing {
        switch self {
        case .jin: return .mu
        case .mu: return .tu
        case .tu: return .shui
        case .shui: return .huo
        case .huo: return .jin
        }
    }

    /// 克我者（克用神者为忌神，为阻）
    var overcomeBy: BaguaWuXing {
        switch self {
        case .mu: return .jin
        case .tu: return .mu
        case .shui: return .tu
        case .huo: return .shui
        case .jin: return .huo
        }
    }
}

// MARK: - 八卦的三才与五行

extension BaguaTrigram {
    /// 京房八宫五行
    nonisolated var wuXing: BaguaWuXing {
        switch self {
        case .qian, .dui: return .jin
        case .zhen, .xun: return .mu
        case .kan: return .shui
        case .li: return .huo
        case .gen, .kun: return .tu
        }
    }

    /// 自然之象：天、地、雷、风、水、火、山、泽
    nonisolated var natureName: String {
        switch self {
        case .qian: return "天"
        case .kun: return "地"
        case .zhen: return "雷"
        case .xun: return "风"
        case .kan: return "水"
        case .li: return "火"
        case .gen: return "山"
        case .dui: return "泽"
        }
    }

    /// 三画卦自下而上，阳为 true
    nonisolated var yaoBits: [Bool] {
        switch self {
        case .qian: return [true, true, true]
        case .kun: return [false, false, false]
        case .zhen: return [true, false, false]
        case .xun: return [false, true, true]
        case .kan: return [false, true, false]
        case .li: return [true, false, true]
        case .gen: return [false, false, true]
        case .dui: return [true, true, false]
        }
    }

    /// 由三画（自下而上）还原经卦
    nonisolated init?(yaoBits: [Bool]) {
        guard yaoBits.count == 3 else { return nil }
        guard let match = BaguaTrigram.allCases.first(where: { $0.yaoBits == yaoBits }) else { return nil }
        self = match
    }

    /// 卦德（《说卦传》）：乾健、坤顺、震动、巽入、坎陷、离丽、艮止、兑说
    nonisolated var de: String {
        switch self {
        case .qian: return "健"
        case .kun: return "顺"
        case .zhen: return "动"
        case .xun: return "入"
        case .kan: return "陷"
        case .li: return "丽"
        case .gen: return "止"
        case .dui: return "说"
        }
    }

    /// 后天八卦的月建与节气（《说卦传》「帝出乎震」顺行）
    nonisolated var monthBranch: String {
        switch self {
        case .zhen: return "卯"
        case .xun: return "辰巳"
        case .li: return "午"
        case .kun: return "未申"
        case .dui: return "酉"
        case .qian: return "戌亥"
        case .kan: return "子"
        case .gen: return "丑寅"
        }
    }

    nonisolated var solarTerm: String {
        switch self {
        case .zhen: return "春分"
        case .xun: return "清明·立夏"
        case .li: return "夏至"
        case .kun: return "大暑·立秋"
        case .dui: return "秋分"
        case .qian: return "霜降·立冬"
        case .kan: return "冬至"
        case .gen: return "大寒·立春"
        }
    }
}

// MARK: - 爻

/// 大衍筮法的四种爻：老阴六、少阳七、少阴八、老阳九。
nonisolated enum BaguaYaoKind: Int, Codable, CaseIterable, Sendable {
    case laoYin = 6
    case shaoYang = 7
    case shaoYin = 8
    case laoYang = 9

    var isYang: Bool { self == .shaoYang || self == .laoYang }
    var isMoving: Bool { self == .laoYin || self == .laoYang }
    var title: String {
        switch self {
        case .laoYin: return "老阴"
        case .shaoYang: return "少阳"
        case .shaoYin: return "少阴"
        case .laoYang: return "老阳"
        }
    }
    /// 变卦之后的爻性
    var changed: BaguaYaoKind {
        switch self {
        case .laoYin: return .shaoYang
        case .laoYang: return .shaoYin
        case .shaoYang, .shaoYin: return self
        }
    }
}

// MARK: - 六十四卦

/// 六十四重卦（上下两经卦相重），卦名与《周易》通行本次序一致。
nonisolated struct BaguaHexagram: Codable, Sendable, Hashable, Identifiable {
    var upper: BaguaTrigram
    var lower: BaguaTrigram

    var id: String { "\(upper.rawValue)\(lower.rawValue)" }

    var ordinal: Int { BaguaHexagramTable.entry(upper: upper, lower: lower)?.ordinal ?? 0 }
    var name: String { BaguaHexagramTable.entry(upper: upper, lower: lower)?.name ?? "未知卦" }

    /// 通行称法：乾为天、水雷屯、火水未济
    var fullName: String {
        if upper == lower { return "\(upper.rawValue)为\(upper.natureName)" }
        return "\(upper.natureName)\(lower.natureName)\(name)"
    }

    var displayTitle: String { "第\(ordinal)卦 · \(fullName)" }

    /// 六爻自下而上
    init(lines: [BaguaYaoKind]) {
        let padded = (0..<6).map { index -> BaguaYaoKind in
            index < lines.count ? lines[index] : .shaoYin
        }
        self.lower = BaguaTrigram(yaoBits: (0..<3).map { padded[$0].isYang }) ?? .qian
        self.upper = BaguaTrigram(yaoBits: (3..<6).map { padded[$0].isYang }) ?? .qian
    }

    init(upper: BaguaTrigram, lower: BaguaTrigram) {
        self.upper = upper
        self.lower = lower
    }

    var yaoBits: [Bool] { lower.yaoBits + upper.yaoBits }
}

/// 六十四卦的上下卦表。ordinal 为《周易》通行本次序。
nonisolated enum BaguaHexagramTable {
    struct Entry: Sendable {
        var ordinal: Int
        var name: String
        var upper: BaguaTrigram
        var lower: BaguaTrigram
    }

    static let entries: [Entry] = [
        Entry(ordinal: 1, name: "乾", upper: .qian, lower: .qian),
        Entry(ordinal: 2, name: "坤", upper: .kun, lower: .kun),
        Entry(ordinal: 3, name: "屯", upper: .kan, lower: .zhen),
        Entry(ordinal: 4, name: "蒙", upper: .gen, lower: .kan),
        Entry(ordinal: 5, name: "需", upper: .kan, lower: .qian),
        Entry(ordinal: 6, name: "讼", upper: .qian, lower: .kan),
        Entry(ordinal: 7, name: "师", upper: .kun, lower: .kan),
        Entry(ordinal: 8, name: "比", upper: .kan, lower: .kun),
        Entry(ordinal: 9, name: "小畜", upper: .xun, lower: .qian),
        Entry(ordinal: 10, name: "履", upper: .qian, lower: .dui),
        Entry(ordinal: 11, name: "泰", upper: .kun, lower: .qian),
        Entry(ordinal: 12, name: "否", upper: .qian, lower: .kun),
        Entry(ordinal: 13, name: "同人", upper: .qian, lower: .li),
        Entry(ordinal: 14, name: "大有", upper: .li, lower: .qian),
        Entry(ordinal: 15, name: "谦", upper: .kun, lower: .gen),
        Entry(ordinal: 16, name: "豫", upper: .zhen, lower: .kun),
        Entry(ordinal: 17, name: "随", upper: .dui, lower: .zhen),
        Entry(ordinal: 18, name: "蛊", upper: .gen, lower: .xun),
        Entry(ordinal: 19, name: "临", upper: .kun, lower: .dui),
        Entry(ordinal: 20, name: "观", upper: .xun, lower: .kun),
        Entry(ordinal: 21, name: "噬嗑", upper: .li, lower: .zhen),
        Entry(ordinal: 22, name: "贲", upper: .gen, lower: .li),
        Entry(ordinal: 23, name: "剥", upper: .gen, lower: .kun),
        Entry(ordinal: 24, name: "复", upper: .kun, lower: .zhen),
        Entry(ordinal: 25, name: "无妄", upper: .qian, lower: .zhen),
        Entry(ordinal: 26, name: "大畜", upper: .gen, lower: .qian),
        Entry(ordinal: 27, name: "颐", upper: .gen, lower: .zhen),
        Entry(ordinal: 28, name: "大过", upper: .dui, lower: .xun),
        Entry(ordinal: 29, name: "坎", upper: .kan, lower: .kan),
        Entry(ordinal: 30, name: "离", upper: .li, lower: .li),
        Entry(ordinal: 31, name: "咸", upper: .dui, lower: .gen),
        Entry(ordinal: 32, name: "恒", upper: .zhen, lower: .xun),
        Entry(ordinal: 33, name: "遁", upper: .qian, lower: .gen),
        Entry(ordinal: 34, name: "大壮", upper: .zhen, lower: .qian),
        Entry(ordinal: 35, name: "晋", upper: .li, lower: .kun),
        Entry(ordinal: 36, name: "明夷", upper: .kun, lower: .li),
        Entry(ordinal: 37, name: "家人", upper: .xun, lower: .li),
        Entry(ordinal: 38, name: "睽", upper: .li, lower: .dui),
        Entry(ordinal: 39, name: "蹇", upper: .kan, lower: .gen),
        Entry(ordinal: 40, name: "解", upper: .zhen, lower: .kan),
        Entry(ordinal: 41, name: "损", upper: .gen, lower: .dui),
        Entry(ordinal: 42, name: "益", upper: .xun, lower: .zhen),
        Entry(ordinal: 43, name: "夬", upper: .dui, lower: .qian),
        Entry(ordinal: 44, name: "姤", upper: .qian, lower: .xun),
        Entry(ordinal: 45, name: "萃", upper: .dui, lower: .kun),
        Entry(ordinal: 46, name: "升", upper: .kun, lower: .xun),
        Entry(ordinal: 47, name: "困", upper: .dui, lower: .kan),
        Entry(ordinal: 48, name: "井", upper: .kan, lower: .xun),
        Entry(ordinal: 49, name: "革", upper: .dui, lower: .li),
        Entry(ordinal: 50, name: "鼎", upper: .li, lower: .xun),
        Entry(ordinal: 51, name: "震", upper: .zhen, lower: .zhen),
        Entry(ordinal: 52, name: "艮", upper: .gen, lower: .gen),
        Entry(ordinal: 53, name: "渐", upper: .xun, lower: .gen),
        Entry(ordinal: 54, name: "归妹", upper: .zhen, lower: .dui),
        Entry(ordinal: 55, name: "丰", upper: .zhen, lower: .li),
        Entry(ordinal: 56, name: "旅", upper: .li, lower: .gen),
        Entry(ordinal: 57, name: "巽", upper: .xun, lower: .xun),
        Entry(ordinal: 58, name: "兑", upper: .dui, lower: .dui),
        Entry(ordinal: 59, name: "涣", upper: .xun, lower: .kan),
        Entry(ordinal: 60, name: "节", upper: .kan, lower: .dui),
        Entry(ordinal: 61, name: "中孚", upper: .xun, lower: .dui),
        Entry(ordinal: 62, name: "小过", upper: .zhen, lower: .gen),
        Entry(ordinal: 63, name: "既济", upper: .kan, lower: .li),
        Entry(ordinal: 64, name: "未济", upper: .li, lower: .kan)
    ]

    static func entry(upper: BaguaTrigram, lower: BaguaTrigram) -> Entry? {
        entries.first { $0.upper == upper && $0.lower == lower }
    }
}

// MARK: - 起卦

/// 大衍筮法：五十策，其用四十有九；分二、挂一、揲四、归奇，三变成一爻，十八变成一卦。
/// 以作者所问之事为种子，同一件事重筮可复现同一卦，换一件事则另起一卦。
nonisolated struct BaguaDivination {
    /// 可复现的伪随机源（SplitMix64），使「同一问同一卦」可复算、可存档、可核对。
    private struct SplitMix64 {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static func seedHash(_ seed: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// 一爻：三变之后余策除以四，得六、七、八、九
    private static func yao(from rng: inout SplitMix64) -> BaguaYaoKind {
        var remaining = 49
        for _ in 0..<3 {
            let left = 1 + Int(rng.next() % UInt64(max(1, remaining - 2)))
            let right = remaining - left - 1
            guard right >= 1 else { return .shaoYin }
            let leftRemainder = left % 4 == 0 ? 4 : left % 4
            let rightRemainder = right % 4 == 0 ? 4 : right % 4
            remaining -= (leftRemainder + rightRemainder + 1)
        }
        let value = remaining / 4
        return BaguaYaoKind(rawValue: value) ?? .shaoYin
    }

    /// 十八变，得六爻，自下而上
    static func lines(seed: String) -> [BaguaYaoKind] {
        var rng = SplitMix64(state: seedHash(seed))
        return (0..<6).map { _ in yao(from: &rng) }
    }

    static func cast(seed: String, castAt: Date = Date()) -> BaguaCast {
        BaguaCast(seed: seed, castAt: castAt, lines: lines(seed: seed))
    }
}

/// 一卦四象：本卦、变卦、互卦、错卦、综卦，皆为《周易》自有之义，不用外添。
nonisolated struct BaguaCast: Codable, Sendable, Equatable {
    var seed: String
    var castAt: Date
    var lines: [BaguaYaoKind]

    var movingLines: [Int] { (0..<lines.count).filter { lines[$0].isMoving }.map { $0 + 1 } }

    var primary: BaguaHexagram { BaguaHexagram(lines: lines) }
    var relating: BaguaHexagram { BaguaHexagram(lines: lines.map(\.changed)) }

    /// 互卦：二三四爻为下卦，三四五爻为上卦，卦中藏卦，是一段戏里没被说出的第二层。
    var nuclear: BaguaHexagram {
        let bits = lines.map(\.isYang)
        guard bits.count == 6 else { return primary }
        let lower = BaguaTrigram(yaoBits: Array(bits[1...3])) ?? .qian
        let upper = BaguaTrigram(yaoBits: Array(bits[2...4])) ?? .qian
        return BaguaHexagram(upper: upper, lower: lower)
    }

    /// 错卦：六爻皆反，是立场完全相反的一方。
    var opposite: BaguaHexagram {
        BaguaHexagram(lines: lines.map { $0.isYang ? .shaoYin : .shaoYang })
    }

    /// 综卦：上下颠倒，是同一件事的另一面。
    var reversedHexagram: BaguaHexagram {
        BaguaHexagram(lines: lines.reversed())
    }

    /// 动爻当位、得中、有应，按爻位理论自算，不让模型臆断。
    var structuralNotes: [String] {
        var notes: [String] = []
        let bits = lines.map(\.isYang)
        for (index, isYang) in bits.enumerated() {
            let position = index + 1
            let shouldBeYang = [1, 3, 5].contains(position)
            if isYang == shouldBeYang { notes.append("第\(position)爻当位") }
            else { notes.append("第\(position)爻失位") }
        }
        if bits.count == 6 {
            for (a, b) in [(0, 3), (1, 4), (2, 5)] where bits[a] != bits[b] {
                notes.append("第\(a + 1)爻与第\(b + 1)爻相应")
            }
            if bits[1] { notes.append("九二得中") } else { notes.append("六二得中") }
            if bits[4] { notes.append("九五得中且居尊位") } else { notes.append("六五得中居尊位") }
        }
        return notes
    }
}

// MARK: - 主爻（朱熹《易学启蒙·考变占》）

/// 一卦以何为主。依动爻多少定占法：程序算定，模型照读，不另立主爻。
nonisolated struct BaguaGoverning: Codable, Sendable, Equatable {
    nonisolated enum Focus: String, Codable, Sendable {
        case primary = "本卦"
        case relating = "之卦"
        case both = "本卦与之卦"
    }

    var focus: Focus
    /// 所占之爻，自下而上 1…6；占卦辞时为空
    var lines: [Int]
    /// 几爻并占时以哪一爻为主
    var mainLine: Int?
    /// 一句说明，给作者看，也给模型照读
    var summary: String
}

nonisolated extension BaguaCast {
    /// 爻名：初九、六二……上六。
    static func yaoName(position: Int, isYang: Bool) -> String {
        let number = isYang ? "九" : "六"
        switch position {
        case 1: return "初" + number
        case 6: return "上" + number
        case 2: return number + "二"
        case 3: return number + "三"
        case 4: return number + "四"
        default: return number + "五"
        }
    }

    /// 本卦第 n 爻之名
    func primaryLineName(_ position: Int) -> String {
        guard position >= 1, position <= lines.count else { return "第\(position)爻" }
        return Self.yaoName(position: position, isYang: lines[position - 1].isYang)
    }

    /// 之卦第 n 爻之名（动爻变过之后）
    func relatingLineName(_ position: Int) -> String {
        guard position >= 1, position <= lines.count else { return "第\(position)爻" }
        return Self.yaoName(position: position, isYang: lines[position - 1].changed.isYang)
    }

    /// 《易学启蒙·考变占》：六爻不变占本卦卦辞；一爻变占本卦变爻；二爻变占本卦两变爻，以上爻为主；
    /// 三爻变占本卦与之卦卦辞，本卦为贞、之卦为悔；四爻变占之卦两不变爻，以下爻为主；
    /// 五爻变占之卦不变爻；六爻变，乾坤占用九用六，余卦占之卦卦辞。
    var governing: BaguaGoverning {
        let moving = movingLines
        let still = lines.indices.map { $0 + 1 }.filter { !moving.contains($0) }
        switch moving.count {
        case 0:
            return BaguaGoverning(focus: .primary, lines: [], mainLine: nil,
                                  summary: "六爻安静：占本卦\(primary.fullName)卦辞，以本卦之象为全剧之势。")
        case 1:
            let line = moving[0]
            return BaguaGoverning(focus: .primary, lines: [line], mainLine: line,
                                  summary: "一爻动：占本卦\(primary.fullName)的\(primaryLineName(line))，全剧以此爻为主。")
        case 2:
            let upper = moving.max() ?? moving[moving.count - 1]
            return BaguaGoverning(focus: .primary, lines: moving, mainLine: upper,
                                  summary: "二爻动：占本卦\(primary.fullName)的\(moving.map(primaryLineName).joined(separator: "、"))，以上爻\(primaryLineName(upper))为主。")
        case 3:
            return BaguaGoverning(focus: .both, lines: moving, mainLine: nil,
                                  summary: "三爻动：占本卦\(primary.fullName)与之卦\(relating.fullName)的卦辞，本卦为贞，之卦为悔。")
        case 4:
            let lower = still.min() ?? 1
            return BaguaGoverning(focus: .relating, lines: still, mainLine: lower,
                                  summary: "四爻动：占之卦\(relating.fullName)的两静爻\(still.map(relatingLineName).joined(separator: "、"))，以下爻\(relatingLineName(lower))为主。")
        case 5:
            let line = still.first ?? 1
            return BaguaGoverning(focus: .relating, lines: [line], mainLine: line,
                                  summary: "五爻动：占之卦\(relating.fullName)唯一的静爻\(relatingLineName(line))。")
        default:
            if primary.upper == .qian && primary.lower == .qian {
                return BaguaGoverning(focus: .primary, lines: [], mainLine: nil,
                                      summary: "六爻皆动：乾卦占用九，六爻皆变。")
            }
            if primary.upper == .kun && primary.lower == .kun {
                return BaguaGoverning(focus: .primary, lines: [], mainLine: nil,
                                      summary: "六爻皆动：坤卦占用六，六爻皆变。")
            }
            return BaguaGoverning(focus: .relating, lines: [], mainLine: nil,
                                  summary: "六爻皆动：占之卦\(relating.fullName)卦辞。")
        }
    }
}

// MARK: - 周天八折

/// 《说卦传》「帝出乎震」的后天流行次序：震、巽、离、坤、兑、乾、坎、艮。
/// 起于东、行一周天、成于东北「成终成始」，正是戏从发端走到归结又留新扣的一圈。
nonisolated enum BaguaZhouTian {
    static let order: [BaguaTrigram] = [.zhen, .xun, .li, .kun, .dui, .qian, .kan, .gen]

    struct Fold: Sendable {
        var index: Int
        var trigram: BaguaTrigram
        var monthBranch: String
        var solarTerm: String
        /// 十二消息卦在当月之象（复、临、泰、大壮、夬、乾、姤、遁、否、观、剥、坤）
        var messageHexagram: String
        var firePhase: String
        var dramaticFunction: String
    }

    static let folds: [Fold] = [
        Fold(index: 1, trigram: .zhen, monthBranch: "卯", solarTerm: "春分",
             messageHexagram: "大壮（四阳）", firePhase: "阳长", dramaticFunction: "发端·脱套破题"),
        Fold(index: 2, trigram: .xun, monthBranch: "辰巳", solarTerm: "清明·立夏",
             messageHexagram: "夬（五阳）→乾（六阳）", firePhase: "阳盛", dramaticFunction: "伏线·密针细线"),
        Fold(index: 3, trigram: .li, monthBranch: "午", solarTerm: "夏至",
             messageHexagram: "姤（一阴生）", firePhase: "阴生", dramaticFunction: "显豁·关目机趣"),
        Fold(index: 4, trigram: .kun, monthBranch: "未申", solarTerm: "大暑·立秋",
             messageHexagram: "遁（二阴）→否（三阴）", firePhase: "阴长", dramaticFunction: "承载·本色人情"),
        Fold(index: 5, trigram: .dui, monthBranch: "酉", solarTerm: "秋分",
             messageHexagram: "观（四阴）", firePhase: "阴长", dramaticFunction: "动情·啼笑相感"),
        Fold(index: 6, trigram: .qian, monthBranch: "戌亥", solarTerm: "霜降·立冬",
             messageHexagram: "剥（五阴）→坤（六阴）", firePhase: "阴盛", dramaticFunction: "极则·当面对质"),
        Fold(index: 7, trigram: .kan, monthBranch: "子", solarTerm: "冬至",
             messageHexagram: "复（一阳来复）", firePhase: "阳复", dramaticFunction: "险关·至暗波澜"),
        Fold(index: 8, trigram: .gen, monthBranch: "丑寅", solarTerm: "大寒·立春",
             messageHexagram: "临（二阳）→泰（三阳）", firePhase: "阳长", dramaticFunction: "归结·成终成始")
    ]

    static func fold(for trigram: BaguaTrigram) -> Fold? {
        folds.first { $0.trigram == trigram }
    }

    /// 动爻落在周天哪一折。下卦三爻管前四折，上卦三爻管后四折：
    /// 初主发端→震（1），二主伏线→巽（2），三主内外之交→坤（4），四主疑→兑（5），五主极盛→乾（6），上主收束→艮（8）。
    /// 离（3）与坎（7）是夏至一阴生、冬至一阳复，天时之转由消息卦来带，不归某一爻。
    static func fold(forMovingLine line: Int) -> Int? {
        switch line {
        case 1: return 1
        case 2: return 2
        case 3: return 4
        case 4: return 5
        case 5: return 6
        case 6: return 8
        default: return nil
        }
    }

    /// 集归何折，由程序定：第 i 集（下标 i-1）落在哪几折。
    /// 集数不少于八：八折均分，余下的从第一折起各多一集；不足八：把八折连续切给各集，余下的从第一集起各多一折。
    static func episodeFoldSpans(total: Int) -> [ClosedRange<Int>] {
        let count = max(1, total)
        let foldCount = folds.count
        var spans: [ClosedRange<Int>] = []
        if count >= foldCount {
            let base = count / foldCount, extra = count % foldCount
            for fold in 1...foldCount {
                let size = base + (fold <= extra ? 1 : 0)
                spans.append(contentsOf: Array(repeating: fold...fold, count: size))
            }
        } else {
            let base = foldCount / count, extra = foldCount % count
            var start = 1
            for episode in 1...count {
                let size = base + (episode <= extra ? 1 : 0)
                spans.append(start...(start + size - 1))
                start += size
            }
        }
        return spans
    }

    /// 每折由程序附上的定象：首折取本卦，末折取变卦（六爻安静则首尾同卦），
    /// 中段四、五两折是互卦浮出的那一层；动爻所落之折是换气重镇，主爻所在之折另行标出。
    static func anchors(for cast: BaguaCast) -> [Int: [String]] {
        var notes: [Int: [String]] = [:]
        let primary = cast.primary
        notes[1, default: []].append(
            "起于本卦\(primary.fullName)：开场的处境取本卦之象，上\(primary.upper.rawValue)\(primary.upper.natureName)为外势，下\(primary.lower.rawValue)\(primary.lower.natureName)为内持。"
        )
        for fold in [4, 5] {
            notes[fold, default: []].append("互卦\(cast.nuclear.fullName)浮出：一直没挑明的第二层，在这一折见光。")
        }
        for line in cast.movingLines {
            if let fold = fold(forMovingLine: line) {
                notes[fold, default: []].append("第\(line)爻（\(cast.primaryLineName(line))）动，落在此折：全剧换气的重镇，这一折的反扣最狠。")
            }
        }
        let governing = cast.governing
        if let main = governing.mainLine, let fold = fold(forMovingLine: main) {
            notes[fold, default: []].append("主爻在此：\(governing.summary)")
        }
        if cast.movingLines.isEmpty {
            notes[8, default: []].append("归于本卦：六爻安静，首尾同卦——回到原处，而人已变。")
        } else {
            notes[8, default: []].append("归于变卦\(cast.relating.fullName)：收束时的处境取变卦之象，从本卦走到这里，靠的是动爻那几步。")
        }
        return notes
    }
}

// MARK: - 人物之间的生克

/// 两位人物之间的五行生克，由各人卦位的五行算定；模型只补「凭什么具体的事」。
nonisolated struct BaguaPersonaBond: Codable, Sendable, Equatable {
    var from: String
    var to: String
    /// 生、克、比和
    var relation: String
    var text: String

    static func web(of personas: [BaguaPersona]) -> [BaguaPersonaBond] {
        func label(_ persona: BaguaPersona) -> String {
            "\(persona.name)（\(persona.trigramRaw)·\(persona.wuXing.rawValue)）"
        }
        var bonds: [BaguaPersonaBond] = []
        for i in personas.indices {
            for j in personas.indices where j > i {
                let a = personas[i], b = personas[j]
                if a.wuXing == b.wuXing {
                    bonds.append(BaguaPersonaBond(from: a.name, to: b.name, relation: "比和",
                                                  text: "\(label(a))与\(label(b))同气比和：可以并肩，也会争同一样东西。"))
                } else if a.wuXing.generates == b.wuXing {
                    bonds.append(BaguaPersonaBond(from: a.name, to: b.name, relation: "生",
                                                  text: "\(label(a))生\(label(b))：前者给后者底气，也因后者而耗。"))
                } else if b.wuXing.generates == a.wuXing {
                    bonds.append(BaguaPersonaBond(from: b.name, to: a.name, relation: "生",
                                                  text: "\(label(b))生\(label(a))：前者给后者底气，也因后者而耗。"))
                } else if a.wuXing.overcomes == b.wuXing {
                    bonds.append(BaguaPersonaBond(from: a.name, to: b.name, relation: "克",
                                                  text: "\(label(a))克\(label(b))：前者压着后者。"))
                } else {
                    bonds.append(BaguaPersonaBond(from: b.name, to: a.name, relation: "克",
                                                  text: "\(label(b))克\(label(a))：前者压着后者。"))
                }
            }
        }
        return bonds
    }
}

// MARK: - 结局形态

/// 收场的两种格局（李渔《闲情偶寄·格局》）：全剧收场是大收煞，中间各集的收尾留扣。
nonisolated enum BaguaEndingMode: String, Codable, Sendable, CaseIterable {
    case gather
    case hook

    var title: String {
        switch self {
        case .gather: return "大收煞 · 收拢"
        case .hook: return "留扣 · 待续"
        }
    }

    /// 提示词里的写法
    var rule: String {
        switch self {
        case .gather:
            return "大收煞：全剧收场，「无包括之痕，而有团圆之趣」——各条线归位，前面埋下的扣在这里一一照应，不另开新的悬念。收束的是结构（哪条线归到哪里、谁回到哪个位置），不是人物的命运；人物的生死与结局归作者，只写到作者能接着下笔的地方。"
        case .hook:
            return "留扣：收尾留一个让人追下去的钩，「宜紧忌宽，宜热忌冷」，令人揣摩下文、不知此事如何结果；不把话说死，也不把同一种扣用两次。"
        }
    }

    /// 第 episode 集的收尾：最后一集默认大收煞（作者可改成留扣，留给续集或下一季），其余各集留扣。
    static func mode(forEpisode episode: Int, total: Int, finalOverride: BaguaEndingMode?) -> BaguaEndingMode {
        episode >= max(1, total) ? (finalOverride ?? .gather) : .hook
    }
}

// MARK: - 用神与六亲

/// 占问先立用神：所问何事、所惧何物、所恃何物。落到戏上，就是主脑（一人一事）、
/// 与主脑相克的一方、与主脑相生的一方——人物网络由此而生，不从外部套类型。
nonisolated struct BaguaYongShen: Codable, Sendable, Equatable {
    var trigram: BaguaTrigram
    var subject: String
    var fear: String
    var support: String

    var element: BaguaWuXing { trigram.wuXing }

    /// 用神所克（我所制，可为我用，也可能反噬）
    var controlled: BaguaWuXing { element.overcomes }
    /// 克用神者（忌神）
    var adversary: BaguaWuXing { element.overcomeBy }
    /// 生用神者（原神）
    var patron: BaguaWuXing { element.generatedBy }
    /// 用神所生（泄神，代价与牺牲）
    var drain: BaguaWuXing { element.generates }

    /// 某一卦对此用神的六亲位
    func relation(of other: BaguaTrigram) -> String {
        let otherElement = other.wuXing
        if otherElement == element { return "比肩" }
        if otherElement == patron { return "原神" }
        if otherElement == adversary { return "忌神" }
        if otherElement == drain { return "泄神" }
        // 我克者为妻财，也就是克原神的那一位，六爻里称仇神：断后援的那只手。
        if otherElement == controlled { return "仇神" }
        return "旁位"
    }
}

// MARK: - 演算阶段

/// 一次完整的周天演算：问卦、起卦、解卦、立世界、生旦谱、周天折、排场录、分集纪。
/// rawValue 只用来显示序号，存档不存工序，在中间插一道是安全的。
nonisolated enum BaguaRitualStage: Int, CaseIterable, Sendable, Identifiable {
    case inquire = 0
    case cast
    case oracle
    case world
    case personas
    case arc
    case staging
    case episodes

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .inquire: return "问卦"
        case .cast: return "起卦"
        case .oracle: return "解卦"
        case .world: return "立世界"
        case .personas: return "生旦谱"
        case .arc: return "周天折"
        case .staging: return "排场录"
        case .episodes: return "每集梗概"
        }
    }

    var subtitle: String {
        switch self {
        case .inquire: return "先问所问何事、所惧何物"
        case .cast: return "大衍十八变，得本卦、变卦、互卦、错卦、综卦"
        case .oracle: return "读象立主脑，定用神与忌神"
        case .world: return "三才：天时、地利、人事"
        case .personas: return "按五行生克立生旦净丑"
        case .arc: return "帝出乎震，一圈八折"
        case .staging: return "出出立关目，冷热相间"
        case .episodes: return "依周天八折逐集推演戏眼、情境与留扣"
        }
    }

    var needsModel: Bool { self != .cast }

    /// 存档里的键：各道之前作者说的话按它存，不随 rawValue 变。
    var key: String {
        switch self {
        case .inquire: return "inquire"
        case .cast: return "cast"
        case .oracle: return "oracle"
        case .world: return "world"
        case .personas: return "personas"
        case .arc: return "arc"
        case .staging: return "staging"
        case .episodes: return "episodes"
        }
    }

    init?(key: String) {
        guard let stage = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = stage
    }

    /// 推演之前先问作者的工序。问卦本身就是在问，起卦在本地算。
    var asksAuthorFirst: Bool { self != .inquire && self != .cast }

    /// 问卡上的一句话：这一道要做什么。
    var briefIntro: String {
        switch self {
        case .inquire, .cast: return ""
        case .oracle: return "照本卦、主爻、变卦、互卦、错卦、综卦读象，立一人一事的主脑，定用神、忌神与原神。"
        case .world: return "天时、地利、人事：在你写下的时代与世界里，立大势与时限、地点与物件、规矩与两方势力。"
        case .personas: return "按本卦卦象与用神的五行生克，为八方排人物的欲望与代价；六亲位由程序算定。"
        case .arc: return "按「帝出乎震，齐乎巽，相见乎离，致役乎坤，说言乎兑，战乎乾，劳乎坎，成言乎艮」排八折。动爻落在哪一折、首尾两折取什么象，由程序按卦定好。"
        case .staging: return "把八折拆成一出一出的排场，冷热相间，出出立关目。排场录是分集纪的底稿，不写进计划。"
        case .episodes: return "程序先按集数定每集归哪一折，AI 再落每集的情境、交锋与结尾：中间各集留扣，最后一集收场。"
        }
    }

    /// 推演之前程序写定的几问：只问作者拿主意的事（感觉、人、画面、取舍），不问知识。都可以不答。
    var briefQuestions: [BaguaBriefQuestion] {
        switch self {
        case .inquire, .cast:
            return []
        case .oracle:
            return [
                BaguaBriefQuestion(question: "看完这部戏，你想让观众带走什么？",
                                   placeholder: "一种感觉，或一句心里话",
                                   options: ["意难平", "痛快", "释然"]),
                BaguaBriefQuestion(question: "主角最不能失去的，是什么？",
                                   placeholder: "一个人、一样东西，或一个名分")
            ]
        case .world:
            return [
                BaguaBriefQuestion(question: "这个世界里一定要有的地方或物件？",
                                   placeholder: "例如：城北的渡口、一本旧账"),
                BaguaBriefQuestion(question: "这个世界最狠的一条规矩？",
                                   placeholder: "谁不能做什么，违者付什么")
            ]
        case .personas:
            return [
                BaguaBriefQuestion(question: "主角是谁？",
                                   placeholder: "名字、身份，一句话就够"),
                BaguaBriefQuestion(question: "一定要有的人物或关系？",
                                   placeholder: "例如：一个不肯认他的父亲"),
                BaguaBriefQuestion(question: "要几位人物？",
                                   placeholder: "也可以写个数",
                                   options: ["五位，少而准", "六七位", "八位，八方齐全"])
            ]
        case .arc:
            return [
                BaguaBriefQuestion(question: "你最想看到的一场戏？",
                                   placeholder: "一个画面就够：谁、在哪、做了什么"),
                BaguaBriefQuestion(question: "绝不想出现的套路？",
                                   placeholder: "例如：失忆；一句话就能解开的误会")
            ]
        case .staging:
            return [
                BaguaBriefQuestion(question: "节奏想要哪一种？",
                                   placeholder: "也可以自己说",
                                   options: ["快节奏短剧，集集有爆点", "张弛有度，冷热相间", "慢热，越往后越紧"])
            ]
        case .episodes:
            return [
                BaguaBriefQuestion(question: "第一集必须抓住观众的那一下？",
                                   placeholder: "一个画面、一句话或一个动作"),
                BaguaBriefQuestion(question: "集尾想留哪种扣？",
                                   placeholder: "也可以自己说",
                                   options: ["悬念：下一步会怎样", "反转：原来不是这样", "情感：他会不会回头"])
            ]
        }
    }

    /// 与四大设计维度的对应
    var aspect: BaguaDesignAspect? {
        switch self {
        case .oracle: return .theme
        case .personas: return .characters
        case .arc: return .plot
        case .staging, .episodes: return .episodes
        case .inquire, .cast, .world: return nil
        }
    }
}

// MARK: - 问卦与推演结果

nonisolated struct BaguaRitualQuestion: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var question: String
    var options: [String]
    var note: String
}

nonisolated struct BaguaRitualAnswer: Codable, Sendable, Equatable {
    var question: String
    var answer: String
}

/// 一道工序之前问作者的一问，程序写定。选项可以点，也可以自己写；都可以不答。
nonisolated struct BaguaBriefQuestion: Sendable, Equatable, Identifiable {
    var question: String
    var placeholder: String
    var options: [String] = []

    var id: String { question }
}

/// 一道工序之前作者说的话：固定几问与 AI 追问的回答、追问本身、自由写的想法。
/// 随演算落盘，送进这一道与之后各道的推演；换卦也不清掉。
nonisolated struct BaguaStageBrief: Codable, Sendable, Equatable {
    /// 你的想法，自由写
    var note: String = ""
    /// 固定几问与 AI 追问的回答，按问题原文对上
    var answers: [BaguaRitualAnswer] = []
    /// AI 追问的问题
    var questions: [BaguaRitualQuestion] = []

    /// 作者一个字都还没说：只有追问、没有回答也算空
    var isEmpty: Bool {
        note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && answers.isEmpty
    }

    func answer(to question: String) -> String {
        answers.first { $0.question == question }?.answer ?? ""
    }

    /// 空白的回答就是没答，拿掉；其余照作者打的字存
    mutating func setAnswer(_ text: String, to question: String) {
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if let index = answers.firstIndex(where: { $0.question == question }) {
            if blank { answers.remove(at: index) } else { answers[index].answer = text }
        } else if !blank {
            answers.append(BaguaRitualAnswer(question: question, answer: text))
        }
    }
}

nonisolated extension BaguaStageBrief {
    enum CodingKeys: String, CodingKey { case note, answers, questions }

    /// 缺哪一栏都按空读；追问读不出就当没问过，作者的回答与想法照样留着。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        answers = (try? c.decodeIfPresent([BaguaRitualAnswer].self, forKey: .answers)) ?? []
        questions = (try? c.decodeIfPresent([BaguaRitualQuestion].self, forKey: .questions)) ?? []
    }
}

/// 解卦：卦象落到戏上的读法。只断势，不判吉凶，不替作者定人物命运。
nonisolated struct BaguaOracleReading: Codable, Sendable, Equatable {
    var image: String          // 卦象总义
    var yongShenTrigramRaw: String = ""  // 用神落在哪一卦
    var yongShen: String       // 用神：所问之事
    var jiShen: String         // 忌神：所阻之力
    var yuanShen: String       // 原神：所恃之力
    var mainBrain: String      // 主脑：一人一事
    var yangCore: String       // 阳仪
    var yinCore: String        // 阴仪
    var coreTension: String    // 阴阳相摩
    var shiWei: String         // 时位：动爻与节气所主
    var verdict: String        // 断语：势之通塞险明
    /// 引号里的句子，在大象表、易理底座和作者原话里都没找到的：详情栏注明「未核对」
    var unverifiedQuotes: [String]? = nil
}

nonisolated extension BaguaOracleReading {
    enum CodingKeys: String, CodingKey {
        case image, yongShenTrigramRaw, yongShen, jiShen, yuanShen, mainBrain
        case yangCore, yinCore, coreTension, shiWei, verdict, unverifiedQuotes
    }

    /// 早先的存档没有用神卦位一栏：缺哪一栏都按空读，整份演算不因一栏读不出而丢。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String { try c.decodeIfPresent(String.self, forKey: key) ?? "" }
        image = try text(.image)
        yongShenTrigramRaw = try text(.yongShenTrigramRaw)
        yongShen = try text(.yongShen)
        jiShen = try text(.jiShen)
        yuanShen = try text(.yuanShen)
        mainBrain = try text(.mainBrain)
        yangCore = try text(.yangCore)
        yinCore = try text(.yinCore)
        coreTension = try text(.coreTension)
        shiWei = try text(.shiWei)
        verdict = try text(.verdict)
        unverifiedQuotes = try c.decodeIfPresent([String].self, forKey: .unverifiedQuotes)
    }
}

nonisolated struct BaguaPersona: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var trigramRaw: String
    var relation: String       // 用神、原神、忌神、仇神、泄神、比肩
    var name: String
    var role: String           // 生、旦、净、末、丑
    var desire: String
    var cost: String
    var tieToMain: String
    /// 作者在详情栏改过：重推时原样留着，写进计划时也照作者的写
    var authorEdited: Bool? = nil

    var trigram: BaguaTrigram { BaguaTrigram(rawValue: trigramRaw) ?? .zhen }
    var wuXing: BaguaWuXing { trigram.wuXing }
    var isAuthorEdited: Bool { authorEdited == true }
}

nonisolated struct BaguaArcFold: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var index: Int
    var trigramRaw: String
    var title: String
    var guanMu: String
    var action: String
    var reversal: String
    var authorEdited: Bool? = nil

    var trigram: BaguaTrigram { BaguaTrigram(rawValue: trigramRaw) ?? .zhen }
    var isAuthorEdited: Bool { authorEdited == true }
}

nonisolated struct BaguaStagingScene: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var foldIndex: Int
    var episodeRange: String
    var title: String
    var hook: String
    var cliffhanger: String
}

/// 周天分集纪：依照周天八折情势线与排场录，按项目总集数推演出的具体单集梗概
nonisolated struct BaguaZhouTianEpisode: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var episode: Int                   // 集号：1, 2, 3...
    var foldIndex: Int                 // 归属周天第几折 (1-8)
    var trigramRaw: String             // 对应卦位（震、巽、离、坤、兑、乾、坎、艮）
    var title: String                  // 本集分集戏题（4-8字）
    var situation: String              // 开场情境与承接（承接上集何事，起于何时何地）
    var conflict: String               // 本集核心矛盾与戏剧动作（一人一事如何推进，遭遇何种阻力）
    var cliffhanger: String            // 集末锁尾留扣与悬念钩子（本集收尾扣子，钩向下一集）
    /// 不足八集时一集管几折：末一折；只管一折时为空
    var foldEnd: Int? = nil
    var authorEdited: Bool? = nil

    var trigram: BaguaTrigram { BaguaTrigram(rawValue: trigramRaw) ?? .zhen }
    var isAuthorEdited: Bool { authorEdited == true }
    /// 本集所管的折，程序分配
    var foldSpan: ClosedRange<Int> { foldIndex...max(foldIndex, foldEnd ?? foldIndex) }
    /// 「第3折」或「第1–4折」
    var foldLabel: String {
        foldSpan.count > 1 ? "第\(foldSpan.lowerBound)–\(foldSpan.upperBound)折" : "第\(foldIndex)折"
    }
}

// MARK: - 写入账本

/// 八卦写进计划的账：每个目标对应哪张卡，上一次写进去的是什么字。
/// 再写入时，只改字仍等于上次所写的目标；作者改过的跳过并告诉作者；目标没了就新建。
nonisolated struct BaguaAdoptionLedger: Codable, Sendable, Equatable {
    /// 目标 → 卡片。key 为 "persona:<uuid>"、"fold:<n>"、"episode:<n>"、"world:<uuid>"
    var beatIDs: [String: UUID] = [:]
    /// 目标 → 八卦上一次写进去的文字。卡片记正文，另有 "premise"（主脑那一行）与 "logline:<n>"
    var written: [String: String] = [:]

    static let premiseKey = "premise"
    static func personaKey(_ id: UUID) -> String { "persona:\(id.uuidString)" }
    static func foldKey(_ index: Int) -> String { "fold:\(index)" }
    static func episodeKey(_ episode: Int) -> String { "episode:\(episode)" }
    static func loglineKey(_ episode: Int) -> String { "logline:\(episode)" }
    static func worldKey(_ id: UUID) -> String { "world:\(id.uuidString)" }

    /// 八卦建过的卡：读作者的卡给 AI 时要排除
    var adoptedBeatIDs: Set<UUID> { Set(beatIDs.values) }

    func hasCards(withPrefix prefix: String) -> Bool {
        beatIDs.keys.contains { $0.hasPrefix(prefix) }
    }
}

nonisolated extension BaguaAdoptionLedger {
    enum CodingKeys: String, CodingKey { case beatIDs, written }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        beatIDs = try c.decodeIfPresent([String: UUID].self, forKey: .beatIDs) ?? [:]
        written = try c.decodeIfPresent([String: String].self, forKey: .written) ?? [:]
    }
}

/// 一次演算的完整存档
nonisolated struct BaguaRitualRecord: Codable, Sendable, Equatable {
    /// 作者起卦前自己写下的这一问
    var invocation: String = ""
    var seed: String
    var cast: BaguaCast?
    var answers: [BaguaRitualAnswer] = []
    var oracle: BaguaOracleReading?
    var world: BaguaWorld? = nil
    var personas: [BaguaPersona] = []
    var folds: [BaguaArcFold] = []
    var stagings: [BaguaStagingScene] = []
    var episodeOutlines: [BaguaZhouTianEpisode] = []
    /// 八卦写进计划的账
    var adoption: BaguaAdoptionLedger? = nil
    /// 作者改过的全剧收场形态；空着就按作品框架：最后一集大收煞
    var endingOverride: BaguaEndingMode? = nil
    /// 各道工序之前作者说的话，键为 `BaguaRitualStage.key`
    var briefs: [String: BaguaStageBrief]? = nil
    var updatedAt: Date = Date()
}

nonisolated extension BaguaRitualRecord {
    enum CodingKeys: String, CodingKey {
        case invocation, seed, cast, answers, oracle, world, personas, folds, stagings
        case episodeOutlines, adoption, endingOverride, briefs, updatedAt
    }

    /// 旧存档缺哪一项都读得出：只有种子是必需的，其余缺了按空补齐。
    /// 新加的几项（世界、账本、收场形态）读不出时也只当没有，不连累整份演算。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seed = try c.decode(String.self, forKey: .seed)
        invocation = try c.decodeIfPresent(String.self, forKey: .invocation) ?? ""
        cast = try c.decodeIfPresent(BaguaCast.self, forKey: .cast)
        answers = try c.decodeIfPresent([BaguaRitualAnswer].self, forKey: .answers) ?? []
        oracle = try c.decodeIfPresent(BaguaOracleReading.self, forKey: .oracle)
        world = try? c.decodeIfPresent(BaguaWorld.self, forKey: .world)
        personas = try c.decodeIfPresent([BaguaPersona].self, forKey: .personas) ?? []
        folds = try c.decodeIfPresent([BaguaArcFold].self, forKey: .folds) ?? []
        stagings = try c.decodeIfPresent([BaguaStagingScene].self, forKey: .stagings) ?? []
        episodeOutlines = try c.decodeIfPresent([BaguaZhouTianEpisode].self, forKey: .episodeOutlines) ?? []
        adoption = try? c.decodeIfPresent(BaguaAdoptionLedger.self, forKey: .adoption)
        endingOverride = try? c.decodeIfPresent(BaguaEndingMode.self, forKey: .endingOverride)
        briefs = try? c.decodeIfPresent([String: BaguaStageBrief].self, forKey: .briefs)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}
// MARK: - 详情栏里可改的字

nonisolated extension BaguaPersona {
    nonisolated enum Field: Sendable { case name, role, desire, cost, tieToMain }

    subscript(field field: Field) -> String {
        get {
            switch field {
            case .name: return name
            case .role: return role
            case .desire: return desire
            case .cost: return cost
            case .tieToMain: return tieToMain
            }
        }
        set {
            switch field {
            case .name: name = newValue
            case .role: role = newValue
            case .desire: desire = newValue
            case .cost: cost = newValue
            case .tieToMain: tieToMain = newValue
            }
        }
    }
}

nonisolated extension BaguaArcFold {
    nonisolated enum Field: Sendable { case title, guanMu, action, reversal }

    subscript(field field: Field) -> String {
        get {
            switch field {
            case .title: return title
            case .guanMu: return guanMu
            case .action: return action
            case .reversal: return reversal
            }
        }
        set {
            switch field {
            case .title: title = newValue
            case .guanMu: guanMu = newValue
            case .action: action = newValue
            case .reversal: reversal = newValue
            }
        }
    }
}

nonisolated extension BaguaZhouTianEpisode {
    nonisolated enum Field: Sendable { case title, situation, conflict, cliffhanger }

    subscript(field field: Field) -> String {
        get {
            switch field {
            case .title: return title
            case .situation: return situation
            case .conflict: return conflict
            case .cliffhanger: return cliffhanger
            }
        }
        set {
            switch field {
            case .title: title = newValue
            case .situation: situation = newValue
            case .conflict: conflict = newValue
            case .cliffhanger: cliffhanger = newValue
            }
        }
    }
}
