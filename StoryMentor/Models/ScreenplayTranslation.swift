import Foundation

/// 剧本的另一种语言版本。正文不变；译文按段落原文存放，正文改了的段落就成了未译，
/// 不会把旧译文套到新句子上。
nonisolated enum ScreenplayTranslationLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case french = "fr"
    case spanish = "es"
    case german = "de"
    case traditionalChinese = "zh-Hant"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .english: "英语"
        case .japanese: "日语"
        case .korean: "韩语"
        case .french: "法语"
        case .spanish: "西班牙语"
        case .german: "德语"
        case .traditionalChinese: "繁体中文"
        }
    }

    /// 发给模型的语言名。
    var promptName: String {
        switch self {
        case .english: "English"
        case .japanese: "日本語 (Japanese)"
        case .korean: "한국어 (Korean)"
        case .french: "Français (French)"
        case .spanish: "Español (Spanish)"
        case .german: "Deutsch (German)"
        case .traditionalChinese: "繁體中文 (Traditional Chinese)"
        }
    }

    /// 拉丁字母的剧本惯例：人物提示、场景标题与转场用大写。
    var usesScreenplayCapitals: Bool {
        switch self {
        case .english, .french, .spanish, .german: true
        case .japanese, .korean, .traditionalChinese: false
        }
    }
}

/// 翻译哪些元素。
nonisolated enum ScreenplayTranslationPart: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 人物提示里的名字。
    case names
    /// 对白、括号提示与歌词。
    case dialogue
    /// 场景标题、动作、转场与镜头。
    case narrative

    var id: String { rawValue }

    var title: String {
        switch self {
        case .names: "人物名"
        case .dialogue: "台词"
        case .narrative: "场景标题与动作"
        }
    }

    static func of(_ type: FountainElementType) -> Self? {
        switch type {
        case .character, .dualDialogue: .names
        case .dialogue, .parenthetical, .lyrics: .dialogue
        case .sceneHeading, .action, .transition, .shot, .general: .narrative
        case .section, .synopsis, .note, .pageBreak: nil
        }
    }
}

/// 一集正文的一种译文。
nonisolated struct ScreenplayTranslation: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var language: ScreenplayTranslationLanguage
    /// 键见 `ScreenplayTranslationKey`，值是译文。
    var entries: [String: String] = [:]
    var updatedAt: Date?

    init(language: ScreenplayTranslationLanguage) {
        self.language = language
    }
}

/// 一段正文在译文里的键：人物按名字（同一人全集一个译名），其他按元素类别和原句。
enum ScreenplayTranslationKey {
    static func key(for type: FountainElementType, text: String) -> String? {
        guard let part = ScreenplayTranslationPart.of(type) else { return nil }
        let body = part == .names ? cue(text).name : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        return part == .names ? "name:" + body : "\(type.rawValue):" + body
    }

    /// 人物提示拆成名字和名字后面的扩展，如“沈清晏（画外音）”。
    static func cue(_ text: String) -> (name: String, suffix: String) {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "@^ ").union(.whitespacesAndNewlines))
        let name = ScreenplayCueName.name(from: trimmed)
        guard let range = trimmed.range(of: name) else { return (name, "") }
        return (name, String(trimmed[range.upperBound...]).trimmingCharacters(in: .whitespaces))
    }

    /// 已译的人物名，长的在前，免得“沈清”先替换掉“沈清晏”的一部分。
    static func names(in translation: ScreenplayTranslation) -> [(source: String, target: String)] {
        translation.entries.compactMap { key, value -> (source: String, target: String)? in
            guard key.hasPrefix("name:"), !value.isEmpty else { return nil }
            return (String(key.dropFirst(5)), value)
        }.sorted { $0.source.count != $1.source.count ? $0.source.count > $1.source.count : $0.source < $1.source }
    }

    /// 还没有译文的一段（比如动作）里出现的人物名换成译名。拉丁字母的译名和汉字之间加空格。
    static func substitutingNames(in text: String, names: [(source: String, target: String)],
                                  language: ScreenplayTranslationLanguage) -> String {
        guard !names.isEmpty else { return text }
        var result = ""
        var index = text.startIndex
        outer: while index < text.endIndex {
            for name in names where text[index...].hasPrefix(name.source) {
                var target = name.target
                if language.usesScreenplayCapitals {
                    if let last = result.last, !last.isWhitespace, !isOpening(last) { target = " " + target }
                    let end = text.index(index, offsetBy: name.source.count)
                    if end < text.endIndex, !text[end].isWhitespace, !isClosing(text[end]) { target += " " }
                }
                result += target
                index = text.index(index, offsetBy: name.source.count)
                continue outer
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    private static func isOpening(_ character: Character) -> Bool { "（(“\"'‘「《【".contains(character) }
    private static func isClosing(_ character: Character) -> Bool {
        "，。、；：！？）)”\"'’」》】…—,.;:!?".contains(character)
    }

    /// 常见人物扩展的译法；查不到就保留原文。
    static func cueSuffix(_ suffix: String, language: ScreenplayTranslationLanguage) -> String {
        guard !suffix.isEmpty, language.usesScreenplayCapitals else { return suffix }
        let inner = suffix.trimmingCharacters(in: CharacterSet(charactersIn: "()（）"))
            .trimmingCharacters(in: .whitespaces)
        let english: [String: String] = [
            "画外音": "V.O.", "旁白": "V.O.", "内心": "V.O.", "内心独白": "V.O.",
            "画外": "O.S.", "幕后": "O.S.", "门外": "O.S.",
            "继续": "CONT'D", "接上": "CONT'D", "续": "CONT'D",
            "电话": "ON PHONE", "电话里": "ON PHONE"
        ]
        if let value = english[inner] { return "(\(value))" }
        if inner.range(of: "\\p{Han}", options: .regularExpression) == nil { return "(\(inner))" }
        return suffix
    }
}

/// 存在项目目录里，每集每种语言一个文件。
@MainActor
enum ScreenplayTranslationStore {
    static let directory = "screenplay-translations"

    static func path(episodeID: UUID, language: ScreenplayTranslationLanguage) -> String {
        "\(directory)/\(episodeID.uuidString)/\(language.rawValue).json"
    }

    static func read(episodeID: UUID, language: ScreenplayTranslationLanguage,
                     store: LockedBundleStore) -> ScreenplayTranslation? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let text = try? store.read(path(episodeID: episodeID, language: language)),
              let value = try? decoder.decode(ScreenplayTranslation.self, from: Data(text.utf8)),
              value.schemaVersion == 1, value.language == language else { return nil }
        return value
    }

    /// 整部剧共用的人物译名，每种语言一个文件：每一集翻译都沿用，在人名库里改一处全剧都变。
    static func namesPath(_ language: ScreenplayTranslationLanguage) -> String {
        "\(directory)/names-\(language.rawValue).json"
    }

    static func readNames(language: ScreenplayTranslationLanguage, store: LockedBundleStore) -> [String: String] {
        guard let text = try? store.read(namesPath(language)),
              let names = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else { return [:] }
        return names
    }

    static func saveNames(_ names: [String: String], language: ScreenplayTranslationLanguage,
                          store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: try encoder.encode(names), as: UTF8.self), to: namesPath(language))
    }

    static func save(_ translation: ScreenplayTranslation, episodeID: UUID, store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try store.write(String(decoding: try encoder.encode(translation), as: UTF8.self),
                        to: path(episodeID: episodeID, language: translation.language))
    }
}
