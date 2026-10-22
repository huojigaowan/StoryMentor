import SwiftUI

/// 常用英文名，只用来提示，不代表任何真实人物。
enum ScreenplayEnglishNameLibrary {
    enum Kind: String, CaseIterable, Identifiable {
        case female, male, surname
        var id: String { rawValue }
        var title: String {
            switch self {
            case .female: "女名"
            case .male: "男名"
            case .surname: "姓"
            }
        }
    }

    static let female = """
    Abigail Alice Amelia Anna Audrey Ava Beatrice Camille Caroline Charlotte Chloe Claire Clara Daisy Eleanor \
    Eliza Ella Emily Emma Evelyn Faye Florence Grace Hannah Harper Hazel Iris Isabel Ivy Jane Josephine Julia \
    June Lily Lucy Lydia Madeline Maggie Margaret Mia Nora Olivia Penelope Rose Ruby Sarah Sophia Stella Violet Vivian
    """.split(separator: " ").map(String.init)

    static let male = """
    Adam Alexander Andrew Arthur Benjamin Caleb Charles Daniel David Edward Elias Ethan Felix Finn Gabriel George \
    Henry Isaac Jack James Jasper Julian Leo Lewis Lucas Luke Marcus Matthew Miles Nathan Noah Oliver Oscar Owen \
    Patrick Peter Rowan Samuel Sebastian Simon Theodore Thomas Victor Vincent Walter William Wyatt
    """.split(separator: " ").map(String.init)

    static let surnames = """
    Adams Allen Bailey Baker Bennett Brooks Carter Clarke Collins Cooper Davies Ellis Evans Fisher Foster Gray \
    Green Hall Harper Hayes Hill Hughes Hunt Jenkins King Lane Lawson Marsh Mason Mitchell Moore Morgan Murphy \
    Parker Pierce Price Reed Russell Shaw Stone Sullivan Taylor Turner Walker Ward Wells West Wood Wright Young
    """.split(separator: " ").map(String.init)

    static func names(_ kind: Kind) -> [String] {
        switch kind {
        case .female: female
        case .male: male
        case .surname: surnames
        }
    }
}

/// 让 AI 读剧本，为人物设计外语版里的名字。只给建议，作者采用后才写进全剧译名。
enum ScreenplayNameDesigner {
    enum Style: String, CaseIterable, Identifiable {
        case auto, transliterate, localize
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: "按剧本判断"
            case .transliterate: "拼音音译"
            case .localize: "起英文名"
            }
        }
    }

    struct Suggestion: Equatable {
        let name: String
        let note: String
    }

    static let scriptUTF16 = 9_000

    private nonisolated struct Request: Encodable {
        struct Character: Encodable {
            let name: String
            let current: String?
            let sampleLines: [String]
            let lineCount: Int
        }
        let targetLanguage: String
        let style: String
        let script: String
        let characters: [Character]
    }

    private nonisolated struct Response: Decodable {
        struct Name: Decodable {
            let source: String
            let name: String
            let note: String?
        }
        let names: [Name]
    }

    static func design(characters: [String], current: [String: String], paragraphs: [ScreenplayResolvedParagraph],
                       text: String, style: Style, projectID: UUID,
                       settings: AISettingsStore) async throws -> [String: Suggestion] {
        var lines: [String: [String]] = [:]
        var counts: [String: Int] = [:]
        var speaker: String?
        for paragraph in paragraphs where !paragraph.text.isEmpty {
            switch paragraph.type {
            case .character, .dualDialogue:
                speaker = ScreenplayTranslationKey.cue(paragraph.text).name
            case .dialogue:
                guard let speaker else { break }
                counts[speaker, default: 0] += 1
                if lines[speaker, default: []].count < 5 {
                    lines[speaker, default: []].append(String(paragraph.text.prefix(80)))
                }
            case .parenthetical:
                break
            default:
                speaker = nil
            }
        }
        let script = String(decoding: Array(text.utf16.prefix(scriptUTF16)), as: UTF16.self)
        let body = Request(
            targetLanguage: ScreenplayTranslationLanguage.english.promptName,
            style: style.rawValue,
            script: script,
            characters: characters.map {
                Request.Character(name: $0, current: current[$0], sampleLines: lines[$0] ?? [], lineCount: counts[$0] ?? 0)
            })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let input = String(decoding: try encoder.encode(body), as: UTF8.self)
        let store = try LockedBundleStore.project(projectID)
        let client = try await ScreenplayTranslationModel.client(settings: settings, override: nil)
        let completion = try await client.perform(task: .designCharacterNames, input: input, store: store,
                                                  revising: nil, context: nil, requestID: UUID())
        let response: Response
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(completion.content)
            response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message("人名建议的回复格式不完整，没有采用任何名字。")
        }
        var result: [String: Suggestion] = [:]
        let known = Set(characters)
        for item in response.names where known.contains(item.source) {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            result[item.source] = Suggestion(name: name, note: item.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
        return result
    }
}

/// 工具 › 英文人名库：本剧人物的英文名（全剧共用，翻译和译文版都按它），
/// AI 按剧本设计人名，以及常用英文名。
struct ScreenplayEnglishNameSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @Environment(AISettingsStore.self) private var settings
    @AppStorage("storymentor.names.style") private var styleRaw = ScreenplayNameDesigner.Style.auto.rawValue
    @State private var characters: [String] = []
    @State private var saved: [String: String] = [:]
    @State private var values: [String: String] = [:]
    @State private var suggestions: [String: ScreenplayNameDesigner.Suggestion] = [:]
    @State private var selected: String?
    @State private var kind = ScreenplayEnglishNameLibrary.Kind.female
    @State private var search = ""
    @State private var isDesigning = false
    @State private var message = ""
    @State private var failed = false
    @State private var task: Task<Void, Never>?

    private var style: ScreenplayNameDesigner.Style { ScreenplayNameDesigner.Style(rawValue: styleRaw) ?? .auto }

    var body: some View {
        SheetFrame(title: "英文人名库", width: 640, dismiss: dismiss) {
            header
            characterList
            listFooter
            Divider()
            library
        }
        .onAppear(perform: load)
        .onDisappear {
            task?.cancel()
            save()
        }
    }

    @ViewBuilder private var header: some View {
        HStack(spacing: 10) {
            Text("本剧人物的英文名").interfaceFont(.caption).foregroundStyle(.secondary)
            Spacer()
            Picker("方式", selection: $styleRaw) {
                ForEach(ScreenplayNameDesigner.Style.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .fixedSize()
            .help("拼音音译保留原名；起英文名按人物和故事世界另起；按剧本判断由 AI 决定")
            if isDesigning {
                ProgressView().controlSize(.small)
                Button("停止") { task?.cancel() }
            } else {
                Button {
                    design()
                } label: {
                    Label("AI 设计人名", systemImage: "sparkles")
                }
                .disabled(characters.isEmpty)
                .help("AI 读这一集的剧本，为每个人物建议英文名；采用后才生效")
            }
        }
        if !message.isEmpty {
            Text(message).interfaceFont(.caption).foregroundStyle(failed ? .red : .secondary)
        }
    }

    @ViewBuilder private var characterList: some View {
        List(selection: $selected) {
            ForEach(characters, id: \.self) { name in
                row(name).tag(name)
            }
        }
        .frame(height: 240)
        .overlay {
            if characters.isEmpty {
                Text("这一集还没有人物。").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var listFooter: some View {
        HStack {
            Text("英文名全剧共用：每一集的翻译、译文版和双语版都用它。")
                .interfaceFont(.caption).foregroundStyle(.tertiary)
            Spacer()
            if suggestions.contains(where: { values[$0.key] != $0.value.name }) {
                Button("全部采用") {
                    for (name, suggestion) in suggestions { values[name] = suggestion.name }
                }
            }
        }
    }

    @ViewBuilder private var library: some View {
        HStack(spacing: 10) {
            Text("常用英文名").interfaceFont(.caption).foregroundStyle(.secondary)
            Picker("类别", selection: $kind) {
                ForEach(ScreenplayEnglishNameLibrary.Kind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            TextField("搜索", text: $search)
        }
        Text(selected.map { "点击填入「\($0)」：名替换名，姓替换姓" } ?? "点击插入到光标处；先选中上面的人物，点击就填入这个人物的英文名")
            .interfaceFont(.caption).foregroundStyle(.tertiary)
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading) {
                ForEach(ScreenplayEnglishNameLibrary.names(kind).filter {
                    search.isEmpty || $0.localizedCaseInsensitiveContains(search)
                }, id: \.self) { name in
                    Button(name) { pick(name) }.buttonStyle(.plain)
                }
            }
        }
        .frame(height: 120)
    }

    private func row(_ name: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name).frame(width: 96, alignment: .leading).lineLimit(1)
            TextField("英文名", text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }))
                .textFieldStyle(.roundedBorder)
                .frame(width: 170)
            if let suggestion = suggestions[name] {
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.name).interfaceFont(.callout.weight(.medium))
                    if !suggestion.note.isEmpty {
                        Text(suggestion.note).interfaceFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                if values[name] != suggestion.name {
                    Button("采用") { values[name] = suggestion.name }
                } else {
                    Image(systemName: "checkmark").foregroundStyle(.secondary)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() {
        let session = context.session
        context.translation?.bind(projectID: session.project.id, episodeID: session.workspace.projectID)
        saved = context.translation?.names(for: .english) ?? [:]
        values = saved
        // 这一集的人物在前，其他集定过译名的人物在后。
        let speakers = context.speakers
        characters = speakers + saved.keys.filter { !speakers.contains($0) }.sorted()
    }

    private func save() {
        let changes = values.filter { saved[$0.key] ?? "" != $0.value.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !changes.isEmpty else { return }
        do {
            try context.translation?.setNames(changes, language: .english)
            saved.merge(changes) { _, new in new }
        } catch {
            message = "英文名没有保存：\(error.localizedDescription)"
            failed = true
        }
    }

    private func pick(_ name: String) {
        guard let selected else {
            context.controller.replaceRange(context.selection, with: name)
            return
        }
        let parts = (values[selected] ?? "").split(separator: " ").map(String.init)
        if kind == .surname {
            values[selected] = ((parts.count > 1 ? parts.dropLast() : parts[...]) + [name]).joined(separator: " ")
        } else {
            values[selected] = ([name] + (parts.count > 1 ? [parts[parts.count - 1]] : [])).joined(separator: " ")
        }
    }

    private func design() {
        let session = context.session
        let text = context.text
        let paragraphs = context.paragraphs
        let names = characters
        let current = values.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        isDesigning = true
        failed = false
        message = "AI 正在读剧本、为 \(names.count) 个人物设计英文名…"
        task = Task {
            defer { isDesigning = false; task = nil }
            do {
                let result = try await ScreenplayNameDesigner.design(
                    characters: names, current: current, paragraphs: paragraphs, text: text, style: style,
                    projectID: session.project.id, settings: settings)
                guard !Task.isCancelled else { return }
                suggestions = result
                message = result.isEmpty
                    ? "这次没有得到可用的名字，可以再试一次。"
                    : "给出了 \(result.count) 个建议；点“采用”或“全部采用”，关闭时保存。"
                failed = result.isEmpty
            } catch {
                if Task.isCancelled || error is CancellationError {
                    message = "已停止。"
                } else {
                    message = "没有完成：\(error.localizedDescription)"
                    failed = true
                }
            }
        }
    }
}
