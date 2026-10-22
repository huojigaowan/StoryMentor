import Foundation

/// 故事页在本地做的检查：对错能由程序判定的，不指望模型自觉。
/// 照搬作者的原话、同一样东西反复出现——查得出来就带着缘故重出一次。
nonisolated enum StoryJourneyChecks {
    // MARK: - 照搬

    /// 只留字和数字：比对时不看标点与空白。
    private static func bare(_ text: String) -> [Character] {
        text.filter { $0.isLetter || $0.isNumber }
    }

    /// 两段字里最长的一段相同的字（不看标点）。
    static func longestShared(_ first: String, _ second: String) -> String {
        let a = bare(first), b = bare(second)
        guard !a.isEmpty, !b.isEmpty else { return "" }
        var previous = [Int](repeating: 0, count: b.count + 1)
        var best = 0, end = 0
        for i in 1...a.count {
            var current = [Int](repeating: 0, count: b.count + 1)
            for j in 1...b.count where a[i - 1] == b[j - 1] {
                current[j] = previous[j - 1] + 1
                if current[j] > best { best = current[j]; end = i }
            }
            previous = current
        }
        return String(a[(end - best)..<end])
    }

    /// 戏里照抄了作者真事里的哪一段。抄得不长不算：人名、物件本来就该原样用。
    /// 真事是让戏从里面长出来，不是把原句搬进去。
    static func copied(from notes: [StoryJourneyNote], in text: String, limit: Int = 12) -> String? {
        var longest: String?
        for note in notes where note.kind == .lived {
            let shared = longestShared(note.answer, text)
            if shared.count >= limit, shared.count > (longest?.count ?? 0) { longest = shared }
        }
        return longest
    }

    // MARK: - 反复出现的词

    /// 虚字与最常见的动作字：带着它们的字串不是一样东西的名字。
    private static let hollow = Set("的了把在是和就都也又还不没她他它我你这那着过给对从向让被到得地个们一上下里说与及而去来有很将之其所以为只才再已会能要想看见听走站坐拿放回出进起开关用做叫问答等谁什么怎哪儿吗呢吧啊着")

    /// 一段字里两到四个字的字串（只在连着的汉字里取，不含虚字）。不靠分词：同一样东西分词常常前后不一。
    static func grams(in text: String) -> Set<String> {
        var found: Set<String> = []
        var run: [Character] = []
        func flush() {
            guard run.count >= 2 else { run = []; return }
            for length in 2...min(4, run.count) {
                for start in 0...(run.count - length) { found.insert(String(run[start..<(start + length)])) }
            }
            run = []
        }
        for character in text {
            let isHan = character.unicodeScalars.allSatisfy { (0x4E00...0x9FFF).contains($0.value) }
            if isHan, !hollow.contains(character) { run.append(character) } else { flush() }
        }
        flush()
        return found
    }

    /// 前面各步里反复出现的词：出现在至少 `minimum` 步里。人名不算。
    /// 出现得越多、越长的排得越前，最多给 `limit` 个；被更长的一个包住、次数又一样的不重复给。
    static func overused(in steps: [String], excluding names: [String], minimum: Int = 3, limit: Int = 6) -> [String] {
        guard steps.count >= minimum else { return [] }
        var counts: [String: Int] = [:]
        for step in steps {
            for gram in grams(in: step) { counts[gram, default: 0] += 1 }
        }
        let frequent = counts.filter { gram, count in
            count >= minimum && !names.contains { !$0.isEmpty && ($0.contains(gram) || gram.contains($0)) }
        }
        let kept = frequent.filter { gram, count in
            !frequent.contains { other, otherCount in other.count > gram.count && other.contains(gram) && otherCount >= count }
        }
        return kept.sorted { ($0.value, $0.key.count, $0.key) > ($1.value, $1.key.count, $1.key) }
            .prefix(limit).map(\.key)
    }

    /// 这段字里又用了哪几个用滥的词。
    static func reused(_ overused: [String], in text: String) -> [String] {
        overused.filter { text.contains($0) }
    }
}
