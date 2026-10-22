import Foundation
import Observation

/// 一段要翻译的正文，按正文先后排列。同一句话、同一个人物只译一次。
struct ScreenplayTranslationUnit: Equatable {
    let key: String
    /// 发给模型的元素名。
    let kind: String
    let text: String
    let speaker: String?
}

enum ScreenplayTranslationUnits {
    static func units(in paragraphs: [ScreenplayResolvedParagraph],
                      parts: Set<ScreenplayTranslationPart>) -> [ScreenplayTranslationUnit] {
        var result: [ScreenplayTranslationUnit] = []
        var seen = Set<String>()
        var speaker: String?
        for paragraph in paragraphs where !paragraph.text.isEmpty {
            let part = ScreenplayTranslationPart.of(paragraph.type)
            if part == .names {
                speaker = ScreenplayTranslationKey.cue(paragraph.text).name
            } else if part != .dialogue {
                speaker = nil
            }
            guard let part, parts.contains(part),
                  let key = ScreenplayTranslationKey.key(for: paragraph.type, text: paragraph.text),
                  seen.insert(key).inserted else { continue }
            let text = part == .names
                ? ScreenplayTranslationKey.cue(paragraph.text).name
                : paragraph.text.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(ScreenplayTranslationUnit(key: key, kind: kind(paragraph.type), text: text,
                                                    speaker: part == .dialogue ? speaker : nil))
        }
        return result
    }

    private static func kind(_ type: FountainElementType) -> String {
        switch type {
        case .character, .dualDialogue: "character"
        case .dialogue: "dialogue"
        case .parenthetical: "parenthetical"
        case .lyrics: "lyrics"
        case .sceneHeading: "sceneHeading"
        case .transition: "transition"
        case .shot: "shot"
        default: "action"
        }
    }
}

/// 当前这一集的译文：读写译文文件，按段落分批请模型翻译。正文从不改动。
@MainActor
@Observable
final class ScreenplayTranslationModel {
    nonisolated static let languageKey = "storymentor.translation.language"
    nonisolated static let partsKey = "storymentor.translation.parts"
    /// 一次请求最多带这么多原文（UTF-16）或这么多段。
    static let batchUTF16 = 2_400
    static let batchLines = 50

    private(set) var translation: ScreenplayTranslation
    /// 换集、换语言或模型写入后加一，译文纸面据此重排；作者在纸面上改一段不加。
    private(set) var revision = 0
    private(set) var isRunning = false
    private(set) var progressDone = 0
    private(set) var progressTotal = 0
    private(set) var message = ""
    private(set) var failed = false
    var parts: Set<ScreenplayTranslationPart> {
        didSet {
            UserDefaults.standard.set(parts.map(\.rawValue).sorted(), forKey: Self.partsKey)
        }
    }

    var language: ScreenplayTranslationLanguage { translation.language }

    @ObservationIgnored private var projectID: UUID?
    @ObservationIgnored private var episodeID: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    #if DEBUG
    /// Unit tests answer without a model.
    @ObservationIgnored var testClient: (any StoryAICompleting)?
    #endif

    init() {
        let defaults = UserDefaults.standard
        let language = defaults.string(forKey: Self.languageKey).flatMap(ScreenplayTranslationLanguage.init(rawValue:))
        translation = ScreenplayTranslation(language: language ?? .english)
        let stored = (defaults.array(forKey: Self.partsKey) as? [String])?
            .compactMap(ScreenplayTranslationPart.init(rawValue:))
        parts = Set(stored ?? [.names, .dialogue])
    }

    /// 打开某一集的译文。同一集同一语言再调用不会重读。
    func bind(projectID: UUID, episodeID: UUID) {
        guard self.projectID != projectID || self.episodeID != episodeID else { return }
        flushSave()
        stop()
        self.projectID = projectID
        self.episodeID = episodeID
        reload()
    }

    func setLanguage(_ language: ScreenplayTranslationLanguage) {
        guard language != translation.language else { return }
        flushSave()
        stop()
        UserDefaults.standard.set(language.rawValue, forKey: Self.languageKey)
        translation = ScreenplayTranslation(language: language)
        reload()
    }

    private func reload() {
        let language = translation.language
        if let projectID, let episodeID, let store = try? LockedBundleStore.project(projectID),
           let saved = ScreenplayTranslationStore.read(episodeID: episodeID, language: language, store: store) {
            translation = saved
        } else {
            translation = ScreenplayTranslation(language: language)
        }
        // 全剧译名优先；这一集里有、全剧还没有的译名补进全剧。
        if let projectID, let store = try? LockedBundleStore.project(projectID) {
            var glossary = ScreenplayTranslationStore.readNames(language: language, store: store)
            var seeded = false
            for (key, value) in translation.entries where key.hasPrefix("name:") && !value.isEmpty {
                let source = String(key.dropFirst(5))
                if glossary[source] == nil { glossary[source] = value; seeded = true }
            }
            for (source, target) in glossary { translation.entries["name:" + source] = target }
            if seeded { try? ScreenplayTranslationStore.saveNames(glossary, language: language, store: store) }
        }
        message = ""
        failed = false
        revision += 1
    }

    /// 某种语言的全剧译名（原名 → 译名）。
    func names(for language: ScreenplayTranslationLanguage) -> [String: String] {
        if language == translation.language {
            return Dictionary(uniqueKeysWithValues: ScreenplayTranslationKey.names(in: translation).map { ($0.source, $0.target) })
        }
        guard let projectID, let store = try? LockedBundleStore.project(projectID) else { return [:] }
        return ScreenplayTranslationStore.readNames(language: language, store: store)
    }

    /// 人名库里定下的译名：写进全剧译名；正在看的语言立刻重排。空字符串表示去掉译名。
    func setNames(_ changes: [String: String], language: ScreenplayTranslationLanguage) throws {
        guard !changes.isEmpty, let projectID else { return }
        let store = try LockedBundleStore.project(projectID)
        try writeGlossary(changes, language: language, store: store)
        guard language == translation.language, let episodeID else { return }
        for (source, target) in changes {
            let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
            translation.entries["name:" + source] = value.isEmpty ? nil : value
        }
        translation.updatedAt = .now
        try ScreenplayTranslationStore.save(translation, episodeID: episodeID, store: store)
        revision += 1
    }

    private func writeGlossary(_ changes: [String: String], language: ScreenplayTranslationLanguage,
                               store: LockedBundleStore) throws {
        var glossary = ScreenplayTranslationStore.readNames(language: language, store: store)
        for (source, target) in changes {
            let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
            glossary[source] = value.isEmpty ? nil : value
        }
        try ScreenplayTranslationStore.saveNames(glossary, language: language, store: store)
    }

    /// 范围内已经有译文的段数与总段数。
    func coverage(in paragraphs: [ScreenplayResolvedParagraph]) -> (done: Int, total: Int) {
        let units = ScreenplayTranslationUnits.units(in: paragraphs, parts: parts)
        let done = units.filter { !(translation.entries[$0.key] ?? "").isEmpty }.count
        return (done, units.count)
    }

    /// 作者在译文纸面上改了一段。空白表示这段回到未译。
    func edit(key: String, text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard translation.entries[key] != (value.isEmpty ? nil : value) else { return }
        translation.entries[key] = value.isEmpty ? nil : value
        translation.updatedAt = .now
        scheduleSave()
        if key.hasPrefix("name:"), let projectID, let store = try? LockedBundleStore.project(projectID) {
            try? writeGlossary([String(key.dropFirst(5)): value], language: translation.language, store: store)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// 翻译范围内的段落；`onlyMissing` 时跳过已有译文的段落。
    func run(paragraphs: [ScreenplayResolvedParagraph], onlyMissing: Bool, settings: AISettingsStore) {
        guard !isRunning, let projectID, let episodeID else { return }
        let units = ScreenplayTranslationUnits.units(in: paragraphs, parts: parts)
        let todo = onlyMissing ? units.filter { (translation.entries[$0.key] ?? "").isEmpty } : units
        guard !todo.isEmpty else {
            message = units.isEmpty ? "范围内没有可翻译的段落。" : "范围内的段落都已译完。"
            failed = false
            return
        }
        // 人物名先译，后面的台词和动作沿用同一译名。
        let batches = Self.batches(todo.filter { $0.kind == "character" })
            + Self.batches(todo.filter { $0.kind != "character" })
        let language = translation.language
        isRunning = true
        failed = false
        progressDone = 0
        progressTotal = todo.count
        message = "正在翻译…"
        var override: (any StoryAICompleting)?
        #if DEBUG
        override = testClient
        #endif
        task = Task { [weak self] in
            defer {
                self?.isRunning = false
                self?.task = nil
            }
            var missed = 0
            var lastError: Error?
            do {
                let store = try LockedBundleStore.project(projectID)
                let client = try await Self.client(settings: settings, override: override)
                for batch in batches {
                    try Task.checkCancellation()
                    guard let self else { return }
                    let input = try self.request(batch, language: language)
                    // 一批回复不完整时重试一次；仍不行就跳过这一批，接着译后面的。
                    var lines: [String: String] = [:]
                    for attempt in 0..<2 {
                        do {
                            let completion = try await client.perform(task: .translateScreenplay, input: input,
                                store: store, revising: nil, context: nil, requestID: UUID())
                            try Task.checkCancellation()
                            lines = try Self.decode(completion.content)
                            break
                        } catch {
                            if error is CancellationError || Task.isCancelled { throw error }
                            if attempt == 1 { lastError = error }
                        }
                    }
                    // 换了集或语言，这一批不属于眼前的译文。
                    guard self.episodeID == episodeID, self.translation.language == language else { return }
                    for (index, unit) in batch.enumerated() {
                        guard let value = lines[String(index + 1)].map(Self.clean), !value.isEmpty else {
                            missed += 1
                            continue
                        }
                        self.translation.entries[unit.key] = unit.kind == "character"
                            ? value.trimmingCharacters(in: CharacterSet(charactersIn: "()（）"))
                            : value
                    }
                    self.translation.updatedAt = .now
                    try ScreenplayTranslationStore.save(self.translation, episodeID: episodeID, store: store)
                    let names = batch.filter { $0.kind == "character" }.compactMap { unit -> (String, String)? in
                        guard let value = self.translation.entries[unit.key] else { return nil }
                        return (unit.text, value)
                    }
                    if !names.isEmpty {
                        try self.writeGlossary(Dictionary(names, uniquingKeysWith: { first, _ in first }),
                                               language: language, store: store)
                    }
                    self.revision += 1
                    self.progressDone += batch.count
                    self.message = "正在翻译 \(self.progressDone)/\(self.progressTotal)…"
                }
                guard let self else { return }
                if missed == 0 {
                    self.message = "已译 \(todo.count) 段。"
                } else {
                    let reason = lastError.map { "（\($0.localizedDescription)）" } ?? ""
                    self.message = "\(missed) 段没有译出\(reason)，再点“翻译”只补这些段。"
                }
                self.failed = missed > 0
            } catch {
                guard let self else { return }
                if error is CancellationError || Task.isCancelled {
                    self.message = "已停止；译好的段落已保存。"
                } else {
                    self.message = "翻译没有完成：\(error.localizedDescription) 译好的段落已保存，正文没有改动。"
                    self.failed = true
                }
            }
        }
    }

    // MARK: - Request

    private nonisolated struct Request: Encodable {
        struct Name: Encodable { let source: String; let target: String }
        struct Line: Encodable { let id: String; let kind: String; let speaker: String?; let text: String }
        let targetLanguage: String
        let glossary: [Name]
        let lines: [Line]
    }

    private func request(_ batch: [ScreenplayTranslationUnit], language: ScreenplayTranslationLanguage) throws -> String {
        let names = translation.entries.compactMap { key, value -> Request.Name? in
            guard key.hasPrefix("name:") else { return nil }
            return Request.Name(source: String(key.dropFirst(5)), target: value)
        }.sorted { $0.source < $1.source }
        let body = Request(
            targetLanguage: language.promptName,
            glossary: names,
            lines: batch.enumerated().map { index, unit in
                Request.Line(id: String(index + 1), kind: unit.kind, speaker: unit.speaker, text: unit.text)
            })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(body), as: UTF8.self)
    }

    static func batches(_ units: [ScreenplayTranslationUnit]) -> [[ScreenplayTranslationUnit]] {
        var result: [[ScreenplayTranslationUnit]] = []
        var current: [ScreenplayTranslationUnit] = []
        var size = 0
        for unit in units {
            let length = unit.text.utf16.count
            if !current.isEmpty, size + length > batchUTF16 || current.count >= batchLines {
                result.append(current)
                current = []
                size = 0
            }
            current.append(unit)
            size += length
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private nonisolated struct Response: Decodable {
        struct Line: Decodable {
            let id: String
            let text: String

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let number = try? container.decode(Int.self, forKey: .id) {
                    id = String(number)
                } else {
                    id = try container.decode(String.self, forKey: .id)
                }
                text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
            }

            private enum CodingKeys: String, CodingKey { case id, text }
        }
        let lines: [Line]
    }

    static func decode(_ content: String) throws -> [String: String] {
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            let response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
            return Dictionary(response.lines.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
        } catch {
            throw WorkbenchError.message("翻译回复格式不完整。")
        }
    }

    /// 一段译文排在一行里。
    private static func clean(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func client(settings: AISettingsStore,
                               override: (any StoryAICompleting)?) async throws -> any StoryAICompleting {
        if let override { return override }
        #if DEBUG
        if CreativePreviewClient.isEnabled { return CreativePreviewClient() }
        #endif
        let configuration = try await settings.readyConfiguration(for: .draft)
        return DeepSeekClient(configuration: configuration)
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.flushSave()
        }
    }

    func flushSave() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        guard let projectID, let episodeID, let store = try? LockedBundleStore.project(projectID) else { return }
        do {
            try ScreenplayTranslationStore.save(translation, episodeID: episodeID, store: store)
        } catch {
            message = "译文没有保存：\(error.localizedDescription)"
            failed = true
        }
    }
}
