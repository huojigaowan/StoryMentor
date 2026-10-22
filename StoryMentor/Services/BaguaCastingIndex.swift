import Foundation

/// 生旦谱里的人在正文哪几集出场：只认人物提示行上与名字一字不差的，不猜别名、不猜称谓。
/// 各集按正文的哈希缓存，正文没变就不重读；只在八卦页看得见时算，不在绘制时算。
@MainActor
enum BaguaCastingIndex {
    struct Entry: Sendable {
        var hash: String
        var names: Set<String>
    }

    /// 一集正文里开口说话的人：人物提示行的名字，去掉 @ 标记与 (V.O.)、（画外音）这类扩展。
    static func cueNames(in text: String) -> Set<String> {
        var names: Set<String> = []
        for paragraph in FountainParser.paragraphs(in: text) where paragraph.inferredType == .character {
            let name = ScreenplayCueName.name(from: paragraph.trimmedText)
            if !name.isEmpty { names.insert(name) }
        }
        return names
    }

    /// 名字 → 出场的集号（从小到大）。cache 以集号为键；正文的哈希没变就沿用上次读出的人名，
    /// 已经没有的集从 cache 里拿掉。
    static func appearances(of names: [String], in texts: [(ordinal: Int, text: String)],
                            cache: inout [Int: Entry]) -> [String: [Int]] {
        let wanted = Set(names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        var result: [String: [Int]] = [:]
        var seen: Set<Int> = []
        for (ordinal, text) in texts {
            seen.insert(ordinal)
            let hash = LockedBundleStore.hash(text)
            let entry: Entry
            if let cached = cache[ordinal], cached.hash == hash {
                entry = cached
            } else {
                entry = Entry(hash: hash, names: cueNames(in: text))
                cache[ordinal] = entry
            }
            for name in wanted where entry.names.contains(name) {
                result[name, default: []].append(ordinal)
            }
        }
        cache = cache.filter { seen.contains($0.key) }
        return result.mapValues { $0.sorted() }
    }

    /// 「出场：第1、2、5集」或「还没上场」
    static func label(for episodes: [Int]?) -> String {
        guard let episodes, !episodes.isEmpty else { return "还没上场" }
        return "出场：第" + episodes.map(String.init).joined(separator: "、") + "集"
    }
}
