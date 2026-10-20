import Foundation

/// Cue typing for the screenplay editor. Quantifiers and body parts are not character names.
nonisolated public enum ScriptEntityTyping {

    public static let characterStopwords: Set<String> = [
        "一共", "一起", "一同", "一行", "一些", "一人", "众人", "大家",
        "所有", "全部", "几个", "数个", "一名", "一位", "一个", "一群",
        "一伙", "一帮", "一根", "一条", "一颗", "一杯", "一瓶", "一份"
    ]

    public static let bodyParts: Set<String> = [
        "手指", "指头", "手", "嘴", "口", "眼", "眼睛", "头", "脸",
        "脚", "腿", "肩", "背", "胸", "腰", "腹", "发", "头发",
        "怀里", "手里", "身后", "脖子", "颈", "喉", "牙", "齿",
        "掌", "拳", "臂", "腕", "膝", "趾"
    ]

    private static let measurePattern = "个|名|位|群|伙|帮|行|根|条|颗|具|份|杯|瓶|只|头|匹|辆|张|把|支|朵|片|块|双|对|串|列|排"

    private static let objectNameSuffixes = [
        "票", "刃", "杯", "弹", "汁", "戒", "带", "枪", "钥", "盒", "书", "信",
        "塔", "毒", "酒", "刀", "剑", "瓶", "壶", "镜", "灯", "绳", "锁", "针",
        "牌", "章", "印", "石", "珠", "钻", "表", "机"
    ]

    public static func isReservedNonCharacterToken(_ raw: String) -> Bool {
        let name = FountainParser.strippedCharacterCueName(raw)
        if characterStopwords.contains(name) { return true }
        if bodyParts.contains(name) { return true }
        if startsWithNumberAndMeasure(name) { return true }
        return false
    }

    public static func isCueCharacterName(_ raw: String) -> Bool {
        let name = FountainParser.strippedCharacterCueName(raw)
        guard !name.isEmpty else { return false }
        if isReservedNonCharacterToken(name) { return false }
        if looksLikeObjectName(name) { return false }
        if FountainParser.actionLikeCJKName(name) { return false }
        return FountainParser.isPlausibleCharacterName(name)
    }

    public static func looksLikeObjectName(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        if name == "钥匙" || name == "信封" { return true }
        return objectNameSuffixes.contains(where: { name.hasSuffix($0) })
    }

    private static func startsWithNumberAndMeasure(_ name: String) -> Bool {
        name.range(
            of: #"^[0-9一二三四五六七八九十百千两]+("# + measurePattern + ")",
            options: .regularExpression
        ) != nil
    }
}
