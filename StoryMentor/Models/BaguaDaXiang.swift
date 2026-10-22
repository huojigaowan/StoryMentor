import Foundation

/// 《象传》大象六十四句，按通行本卦序排列（与 `BaguaHexagramTable` 的 ordinal 一致）。
/// 原文取自维基文库《周易》各卦「象曰」的首句（简体本），2026-11-06 逐卦抓取核对，未凭记忆改字。
/// 解卦、周天折只许引这里的原句；模型引了表外的句子，详情栏注明「未核对」。
nonisolated enum BaguaDaXiang {
    static let lines: [String] = [
        "天行健，君子以自强不息。", // 1 乾
        "地势坤，君子以厚德载物。", // 2 坤
        "云雷，屯；君子以经纶。", // 3 屯
        "山下出泉，蒙；君子以果行育德。", // 4 蒙
        "云上于天，需；君子以饮食宴乐。", // 5 需
        "天与水违行，讼；君子以作事谋始。", // 6 讼
        "地中有水，师；君子以容民畜众。", // 7 师
        "地上有水，比；先王以建万国，亲诸侯。", // 8 比
        "风行天上，小畜，君子以懿文德。", // 9 小畜
        "上天下泽，履；君子以辨上下，定民志。", // 10 履
        "天地交，泰；后以财成天地之道，辅相天地之宜，以左右民。", // 11 泰
        "天地不交，否；君子以俭德辟难，不可荣以禄。", // 12 否
        "天与火，同人；君子以类族辨物。", // 13 同人
        "火在天上，大有；君子以遏恶扬善，顺天休命。", // 14 大有
        "地中有山，谦；君子以裒多益寡，称物平施。", // 15 谦
        "雷出地奋，豫。先王以作乐崇德，殷荐之上帝，以配祖考。", // 16 豫
        "泽中有雷，随；君子以向晦入宴息。", // 17 随
        "山下有风，蛊；君子以振民育德。", // 18 蛊
        "泽上有地，临；君子以教思无穷，容保民无疆。", // 19 临
        "风行地上，观；先王以省方，观民设教。", // 20 观
        "雷电噬嗑；先王以明罚敕法。", // 21 噬嗑
        "山下有火，贲；君子以明庶政，无敢折狱。", // 22 贲
        "山附地上，剥；上以厚下，安宅。", // 23 剥
        "雷在地中，复；先王以至日闭关，商旅不行，后不省方。", // 24 复
        "天下雷行，物与无妄；先王以茂对时，育万物。", // 25 无妄
        "天在山中，大畜；君子以多识前言往行，以畜其德。", // 26 大畜
        "山下有雷，颐；君子以慎言语，节饮食。", // 27 颐
        "泽灭木，大过。君子以独立不惧，遁世无闷。", // 28 大过
        "水洊至，习坎；君子以常德行，习教事。", // 29 坎
        "明两作离，大人以继明照于四方。", // 30 离
        "山上有泽，咸；君子以虚受人。", // 31 咸
        "雷风，恒；君子以立不易方。", // 32 恒
        "天下有山，遁；君子以远小人，不恶而严。", // 33 遁
        "雷在天上，大壮；君子以非礼弗履。", // 34 大壮
        "明出地上，晋；君子以自昭明德。", // 35 晋
        "明入地中，明夷；君子以莅众，用晦而明。", // 36 明夷
        "风自火出，家人；君子以言有物，而行有恒。", // 37 家人
        "上火下泽，睽；君子以同而异。", // 38 睽
        "山上有水，蹇；君子以反身修德。", // 39 蹇
        "雷雨作，解；君子以赦过宥罪。", // 40 解
        "山下有泽，损；君子以惩忿窒欲。", // 41 损
        "风雷，益；君子以见善则迁，有过则改。", // 42 益
        "泽上于天，夬；君子以施禄及下，居德则忌。", // 43 夬
        "天下有风，姤；后以施命诰四方。", // 44 姤
        "泽上于地，萃；君子以除戎器，戒不虞。", // 45 萃
        "地中生木，升；君子以顺德，积小以高大。", // 46 升
        "泽无水，困；君子以致命遂志。", // 47 困
        "木上有水，井；君子以劳民劝相。", // 48 井
        "泽中有火，革；君子以治历明时。", // 49 革
        "木上有火，鼎；君子以正位凝命。", // 50 鼎
        "洊雷，震；君子以恐惧修省。", // 51 震
        "兼山，艮；君子以思不出其位。", // 52 艮
        "山上有木，渐；君子以居贤德，善俗。", // 53 渐
        "泽上有雷，归妹；君子以永终知敝。", // 54 归妹
        "雷电皆至，丰；君子以折狱致刑。", // 55 丰
        "山上有火，旅；君子以明慎用刑，而不留狱。", // 56 旅
        "随风，巽；君子以申命行事。", // 57 巽
        "丽泽，兑；君子以朋友讲习。", // 58 兑
        "风行水上，涣；先王以享于帝立庙。", // 59 涣
        "泽上有水，节；君子以制数度，议德行。", // 60 节
        "泽上有风，中孚；君子以议狱缓死。", // 61 中孚
        "山上有雷，小过；君子以行过乎恭，丧过乎哀，用过乎俭。", // 62 小过
        "水在火上，既济；君子以思患而豫防之。", // 63 既济
        "火在水上，未济；君子以慎辨物居方。"  // 64 未济
    ]

    /// 第 ordinal 卦的大象；序号不在 1…64 时为空
    static func line(ordinal: Int) -> String? {
        guard (1...lines.count).contains(ordinal) else { return nil }
        return lines[ordinal - 1]
    }

    static func line(for hexagram: BaguaHexagram) -> String? {
        line(ordinal: hexagram.ordinal)
    }

    /// 去掉标点、符号与空白，只留字，用来比对引文
    static func normalized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars
        where !CharacterSet.punctuationCharacters.contains(scalar)
            && !CharacterSet.symbols.contains(scalar)
            && !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// 文中引号里的句子：「」与“”，去掉标点后不足四个字的（多半是术语）不算
    static func quotations(in text: String) -> [String] {
        var quotes: [String] = []
        for (open, close) in [("「", "」"), ("“", "”"), ("『", "』")] {
            var rest = text[...]
            while let start = rest.range(of: open) {
                let after = rest[start.upperBound...]
                guard let end = after.range(of: close) else { break }
                let quote = String(after[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if normalized(quote).count >= 4 { quotes.append(quote) }
                rest = after[end.upperBound...]
            }
        }
        return quotes
    }

    /// 不在已知原文里的引句。known 是程序给模型的原文：大象、易理底座、作者的话
    static func unverified(_ quotes: [String], known: [String]) -> [String] {
        let sources = known.map(normalized).filter { !$0.isEmpty }
        var seen: Set<String> = []
        return quotes.filter { quote in
            let words = normalized(quote)
            guard !words.isEmpty, seen.insert(words).inserted else { return false }
            return !sources.contains { $0.contains(words) }
        }
    }
}
