import SwiftUI

/// 导出 › Word（征稿版）：按征稿写明的字体、字号和行距排 Word，元素的版式照打印版
/// （Final Draft 版式）；可以同时存一份版式相同的 PDF。设置下次导出还在。
struct ScreenplaySubmissionExportSheet: View {
    enum Scope: String, CaseIterable, Identifiable {
        case current = "本集"
        case all = "全剧"
        case first = "前几集"

        var id: String { rawValue }
    }

    struct Episodes {
        var episodes: [ScreenplaySubmission.Episode]
        /// 范围里还没有正文、没有写进去的集。
        var missing: [Int]
    }

    let projectTitle: String
    /// 范围里各集的正文和版式；全剧时每一集按它自己的元素样式。
    let episodes: (Scope, Int) throws -> Episodes
    let onExported: (String) -> Void
    let dismiss: () -> Void

    @AppStorage("storymentor.submission.format") private var storedFormat = ""
    @AppStorage("storymentor.submission.contest") private var contest = ""
    @AppStorage("storymentor.submission.category") private var category = ""
    @AppStorage("storymentor.submission.author") private var author = ""
    @AppStorage("storymentor.submission.phone") private var phone = ""
    @AppStorage("storymentor.submission.alsoPDF") private var alsoPDF = true
    @State private var format = ScreenplaySubmissionFormat()
    @State private var scope = Scope.current
    @State private var firstCount = 10
    @State private var status = ""
    @State private var didLoad = false

    private var canExport: Bool { format.aiNote != .used || format.aiStatement != nil }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("范围", selection: $scope) {
                        ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if scope == .first {
                        Stepper("前 \(firstCount) 集", value: $firstCount, in: 1...300)
                    }
                }
                Section("版式") {
                    Picker("征稿要求", selection: preset) {
                        ForEach(ScreenplaySubmissionFormat.presets) { Text($0.title).tag(Optional($0.id)) }
                        Text("自定义").tag(String?.none)
                    }
                    if let chosen = format.preset {
                        caption(chosen.detail)
                    }
                    faceRow("正文", face: $format.bodyFace, size: $format.bodySize)
                    faceRow("标题", face: $format.titleFace, size: $format.titleSize)
                    Picker("行距", selection: $format.lineSpacing) {
                        Text("单倍").tag(1.0)
                        Text("1.5 倍").tag(1.5)
                        Text("2 倍").tag(2.0)
                    }
                    caption("人物名、对白、括注的缩进和段距照打印版（Final Draft 版式）；纸张 A4，页码在右上角，首页不印。标题页不写进去。")
                }
                Section("作者信息") {
                    Toggle("匿名评审：剧本里不写作者姓名、单位", isOn: $format.anonymous)
                    TextField("作者名", text: $author)
                    caption(format.anonymous ? "作者名只用在文件名里；文件属性里也不写作者。" : "作者名写在作品名下面，也写进文件名和文件属性。")
                }
                Section("AI 使用说明") {
                    Picker("写在作品名下面", selection: $format.aiNote) {
                        ForEach(ScreenplaySubmissionFormat.AINote.allCases) { Text($0.title).tag($0) }
                    }
                    if format.aiNote == .notUsed {
                        caption("写作：AI 使用说明：" + ScreenplaySubmissionFormat.notUsedStatement)
                    }
                    if format.aiNote == .used {
                        TextField("AI 做了什么，你自己做了什么", text: $format.aiDetail, axis: .vertical)
                            .lineLimit(3...6)
                    }
                    caption("政府类征集要求主要人物和情节用了 AI 的特别标注并说明；上海七猫大赛禁止使用 AI（包括润色）。软件不知道写作时是否用过 AI，请按实际情况选。")
                }
                Section("文件名") {
                    TextField("赛事/平台", text: $contest)
                    TextField("类别", text: $category, prompt: Text("如：短剧、大型+话剧"))
                    TextField("手机号", text: $phone)
                    LabeledContent("文件名", value: fileName("docx"))
                    Toggle("同时存一份版式相同的 PDF", isOn: $alsoPDF)
                }
            }
            .formStyle(.grouped)
            HStack {
                if !status.isEmpty {
                    Text(status)
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("取消", action: dismiss)
                    .keyboardShortcut(.cancelAction)
                Button("导出…", action: export)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canExport)
            }
            .padding(16)
        }
        .frame(width: 540, height: 680)
        .onAppear(perform: load)
        .onChange(of: format) { _, value in
            guard didLoad, let data = try? JSONEncoder().encode(value) else { return }
            storedFormat = String(decoding: data, as: UTF8.self)
        }
    }

    private var preset: Binding<String?> {
        Binding(get: { format.preset?.id }, set: { id in
            guard let preset = ScreenplaySubmissionFormat.presets.first(where: { $0.id == id }) else { return }
            preset.apply(&format)
        })
    }

    private func faceRow(_ title: String, face: Binding<ScreenplaySubmissionFormat.Face>,
                         size: Binding<ScreenplaySubmissionFormat.Size>) -> some View {
        LabeledContent(title) {
            HStack {
                Picker(title, selection: face) {
                    ForEach(ScreenplaySubmissionFormat.Face.allCases) { Text($0.title).tag($0) }
                }
                Picker("字号", selection: size) {
                    ForEach(ScreenplaySubmissionFormat.Size.allCases) { Text($0.title).tag($0) }
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .interfaceFont(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fileName(_ fileExtension: String) -> String {
        ScreenplaySubmission.fileName(parts: [contest, category, projectTitle, author, phone], fileExtension: fileExtension)
    }

    private func load() {
        if let data = storedFormat.data(using: .utf8),
           let saved = try? JSONDecoder().decode(ScreenplaySubmissionFormat.self, from: data) {
            format = saved
        }
        didLoad = true
    }

    private func export() {
        do {
            var settings = format
            settings.author = author
            let range = try episodes(scope, firstCount)
            guard !range.episodes.isEmpty else {
                status = "范围里的集都还没有正文。"
                return
            }
            let layout = ScreenplaySubmission.layout(title: projectTitle, episodes: range.episodes, format: settings)
            var files = [ManuscriptExport.File(name: fileName("docx"), data: ScreenplaySubmissionDocx.data(layout), watermark: "")]
            if alsoPDF {
                files.append(ManuscriptExport.File(name: fileName("pdf"), data: ScreenplaySubmissionPDF.data(layout), watermark: ""))
            }
            guard let urls = try ManuscriptExport.promptAndWrite(files) else { return }
            var message = "已写入 " + urls.map(\.lastPathComponent).joined(separator: "、") + "。"
            if !range.missing.isEmpty {
                message += "\(Self.episodeList(range.missing))还没有正文，没有写进去。"
            }
            onExported(message)
            dismiss()
        } catch {
            status = error.localizedDescription
        }
    }

    /// “第 3 集”“第 5、7、9–40 集”。
    static func episodeList(_ ordinals: [Int]) -> String {
        var parts: [String] = []
        var index = 0
        let sorted = ordinals.sorted()
        while index < sorted.count {
            var end = index
            while end + 1 < sorted.count, sorted[end + 1] == sorted[end] + 1 { end += 1 }
            parts.append(end - index >= 2 ? "\(sorted[index])–\(sorted[end])"
                : (index...end).map { String(sorted[$0]) }.joined(separator: "、"))
            index = end + 1
        }
        return "第 " + parts.joined(separator: "、") + " 集"
    }
}
