import AppKit
import PDFKit
import SwiftUI

/// 分屏第二栏显示什么：同一集正文（可编辑），或它的译文、双语对照。
enum ScreenplaySecondPaneMode: String, CaseIterable, Identifiable {
    case script, translated, bilingual
    var id: String { rawValue }
    var title: String {
        switch self {
        case .script: "正文"
        case .translated: "译文"
        case .bilingual: "双语"
        }
    }
}

/// 分屏的第二栏。正文模式是第二个真正的编辑器，与第一栏编辑同一集；
/// 译文与双语模式排出另一种语言的版本，译文可以就地改，正文不变。
struct ScreenplaySecondPane<Editor: View>: View {
    let session: ScreenplayStudioSession
    let model: ScreenplayTranslationModel
    let paperColor: ScreenplayPaperColor
    /// 纸面最大缩放；栏宽不够时缩小到正好放下一页宽。
    let zoom: Double
    let editor: Editor
    @AppStorage("storymentor.screenplay.second-pane") private var modeRaw = ScreenplaySecondPaneMode.script.rawValue
    @Environment(AISettingsStore.self) private var settings
    @State private var exportError: String?

    init(session: ScreenplayStudioSession, model: ScreenplayTranslationModel, paperColor: ScreenplayPaperColor,
         zoom: Double, @ViewBuilder editor: () -> Editor) {
        self.session = session
        self.model = model
        self.paperColor = paperColor
        self.zoom = zoom
        self.editor = editor()
    }

    private var mode: ScreenplaySecondPaneMode { ScreenplaySecondPaneMode(rawValue: modeRaw) ?? .script }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if mode == .script {
                editor
            } else {
                translationPaper
            }
        }
        .task(id: session.workspace.projectID) {
            model.bind(projectID: session.project.id, episodeID: session.workspace.projectID)
        }
        .onDisappear { model.flushSave() }
        .alert("无法导出", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(exportError ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Picker("第二栏", selection: $modeRaw) {
                ForEach(ScreenplaySecondPaneMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("第二栏显示正文、译文，或原文与译文对照")
            if mode != .script {
                languageMenu
                Text(statusText)
                    .interfaceFont(.caption)
                    .foregroundStyle(model.failed ? .red : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(statusText)
                Spacer(minLength: 4)
                if model.isRunning {
                    ProgressView().controlSize(.small)
                    Button("停止") { model.stop() }
                } else {
                    translateMenu
                }
                exportMenu
            } else {
                Spacer(minLength: 0)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 34)
    }

    private var languageMenu: some View {
        Menu {
            ForEach(ScreenplayTranslationLanguage.allCases) { language in
                Toggle(language.title, isOn: Binding(
                    get: { model.language == language },
                    set: { if $0 { model.setLanguage(language) } }))
            }
        } label: {
            Text(model.language.title)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("译成哪种语言；每种语言的译文分开保存")
    }

    private var translateMenu: some View {
        Menu {
            Button("翻译未译段落") { run(onlyMissing: true) }
            Button("全部重新翻译") { run(onlyMissing: false) }
            Divider()
            Section("翻译范围") {
                ForEach(ScreenplayTranslationPart.allCases) { part in
                    Toggle(part.title, isOn: Binding(
                        get: { model.parts.contains(part) },
                        set: { on in
                            if on { model.parts.insert(part) } else if model.parts.count > 1 { model.parts.remove(part) }
                        }))
                }
            }
        } label: {
            Label("翻译", systemImage: "character.bubble")
        } primaryAction: {
            run(onlyMissing: true)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("用 AI 翻译范围内还没有译文的段落；正文不会改动")
    }

    private var exportMenu: some View {
        Menu {
            Button("导出\(model.language.title)版 PDF…") { export(.translated) }
            Button("导出双语对照 PDF…") { export(.bilingual) }
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("按打印版式导出译文版或双语对照版")
        .accessibilityLabel("导出译文")
    }

    private var paragraphs: [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: session.text, assignments: session.paragraphAssignments,
                                             styles: session.workspace.elementStyles)
    }

    private var statusText: String {
        if model.isRunning || model.failed { return model.message }
        let coverage = model.coverage(in: paragraphs)
        if coverage.total == 0 { return "范围内没有可翻译的段落" }
        if coverage.done == 0 { return "还没有译文 · 共 \(coverage.total) 段" }
        return "已译 \(coverage.done)/\(coverage.total) 段"
    }

    private func run(onlyMissing: Bool) {
        _ = session.editor.flushEditing()
        model.run(paragraphs: paragraphs, onlyMissing: onlyMissing, settings: settings)
    }

    private var layoutMode: ScreenplayPrintRenderer.TranslationLayout.Mode {
        mode == .bilingual ? .bilingual : .translated
    }

    private func export(_ mode: ScreenplayPrintRenderer.TranslationLayout.Mode) {
        _ = session.editor.flushEditing()
        model.flushSave()
        let layout = ScreenplayPrintRenderer.TranslationLayout(mode: mode, translation: model.translation)
        guard let data = ScreenplayPrintRenderer.render(
            text: session.text, assignments: session.paragraphAssignments, styles: session.workspace.elementStyles,
            document: session.documentOptions, production: session.productionOptions, settings: .init(),
            translation: layout), let pdf = PDFDocument(data: data), pdf.pageCount > 0 else {
            exportError = "无法生成 PDF。"
            return
        }
        let episode = session.project.currentEpisode.map { "第\($0.ordinal)集 " } ?? ""
        let part = episode + (mode == .bilingual ? "双语对照（\(model.language.title)）" : "\(model.language.title)版")
        do {
            _ = try ManuscriptExport.promptAndWrite(ManuscriptExport.File(
                name: ManuscriptExport.filename(session.project.title, part), data: data,
                watermark: session.documentOptions.watermarkText))
        } catch {
            exportError = error.localizedDescription
        }
    }

    // MARK: - Paper

    private var translationPaper: some View {
        GeometryReader { proxy in
            let document = session.documentOptions
            let contentWidth = CGFloat(document.pageWidth - document.marginLeft - document.marginRight)
            let fitted = min(zoom, max(0.5, (Double(proxy.size.width) - 30) / document.pageWidth))
            let ink = paperColor.ink ?? ScreenplayEditorPalette.primaryText
            let translationLayout = ScreenplayPrintRenderer.TranslationLayout(
                mode: layoutMode, translation: model.translation, parts: model.parts)
            let text = session.text
            let assignments = session.paragraphAssignments
            let styles = session.workspace.elementStyles
            ScreenplayTranslationPaper(
                token: .init(text: text, assignments: assignments, styles: styles,
                             options: session.workspace.documentOptionsData, mode: layoutMode,
                             revision: model.revision, parts: model.parts, paper: paperColor, scale: fitted),
                build: {
                    ScreenplayPrintRenderer.translationPreview(
                        text: text, assignments: assignments, styles: styles, document: document,
                        layout: translationLayout, ink: ink, scale: CGFloat(fitted))
                },
                contentWidth: contentWidth * CGFloat(fitted),
                paperColor: paperColor,
                onEdit: { key, value in model.edit(key: key, text: value) })
        }
        .background(paperColor.swatch)
    }
}

/// 译文纸面：只读的版式，只有译文那部分可以改，改动存回译文。
struct ScreenplayTranslationPaper: NSViewRepresentable {
    /// 这些变了才重排纸面；作者在纸面上改译文不重排，光标不跳。
    struct Token: Equatable {
        let text: String
        let assignments: [ScreenplayParagraphElementAssignment]
        let styles: [ScreenplayElementStyleDefinition]
        let options: Data?
        let mode: ScreenplayPrintRenderer.TranslationLayout.Mode
        let revision: Int
        let parts: Set<ScreenplayTranslationPart>
        let paper: ScreenplayPaperColor
        let scale: Double
    }

    let token: Token
    let build: () -> (text: NSAttributedString, segments: [ScreenplayPrintRenderer.TranslationSegment?])
    let contentWidth: CGFloat
    let paperColor: ScreenplayPaperColor
    let onEdit: (String, String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        let text = ScreenplayTranslationTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        text.delegate = context.coordinator
        text.isRichText = true
        text.isEditable = true
        text.isSelectable = true
        text.allowsUndo = true
        text.importsGraphics = false
        text.usesFindBar = true
        text.drawsBackground = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isHorizontallyResizable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.minSize = NSSize(width: 0, height: 0)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainerInset = NSSize(width: 0, height: 36)
        text.textContainer?.widthTracksTextView = false
        text.textContainer?.lineFragmentPadding = 0
        text.setAccessibilityLabel("译文纸面：只有译文可以修改")
        scroll.documentView = text
        context.coordinator.textView = text
        apply(to: scroll, context: context, force: true)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        apply(to: scroll, context: context, force: false)
    }

    private func apply(to scroll: NSScrollView, context: Context, force: Bool) {
        let coordinator = context.coordinator
        coordinator.onEdit = onEdit
        guard let text = coordinator.textView else { return }
        scroll.backgroundColor = paperColor.paper
        text.insertionPointColor = paperColor.caret
        if text.textContainer?.size.width != contentWidth {
            text.textContainer?.size = NSSize(width: contentWidth, height: CGFloat.greatestFiniteMagnitude)
            (text as? ScreenplayTranslationTextView)?.centerTextContainer()
        }
        guard force || coordinator.token != token else { return }
        coordinator.token = token
        let built = build()
        let origin = scroll.contentView.bounds.origin
        let selection = text.selectedRange()
        coordinator.isApplying = true
        text.textStorage?.setAttributedString(built.text)
        coordinator.segments = built.segments
        let length = text.textStorage?.length ?? 0
        text.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        coordinator.isApplying = false
        coordinator.undo.removeAllActions()
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var textView: NSTextView?
        var token: Token?
        var segments: [ScreenplayPrintRenderer.TranslationSegment?] = []
        var isApplying = false
        var onEdit: (String, String) -> Void = { _, _ in }
        /// 纸面自己的撤销，不和正文编辑器或窗口的撤销混在一起；重排时清空。
        let undo = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        /// 第几段（第几行）以及它的范围，不含行尾换行符。
        private func line(at location: Int, in text: NSString) -> (index: Int, range: NSRange) {
            let range = text.lineRange(for: NSRange(location: min(location, text.length), length: 0))
            var index = 0
            text.enumerateSubstrings(in: NSRange(location: 0, length: range.location),
                                     options: [.byParagraphs, .substringNotRequired]) { _, _, _, _ in index += 1 }
            let body = text.substring(with: range).hasSuffix("\n") ? range.length - 1 : range.length
            return (index, NSRange(location: range.location, length: max(0, body)))
        }

        private func editableRange(at location: Int, in text: NSString)
            -> (segment: ScreenplayPrintRenderer.TranslationSegment, range: NSRange)? {
            let line = line(at: location, in: text)
            guard line.index < segments.count, let segment = segments[line.index] else { return nil }
            let start = line.range.location + segment.prefix
            let end = NSMaxRange(line.range) - segment.suffix
            guard end >= start else { return nil }
            return (segment, NSRange(location: start, length: end - start))
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            if isApplying { return true }
            guard let replacement = replacementString,
                  !replacement.contains(where: \.isNewline),
                  let editable = editableRange(at: range.location, in: textView.string as NSString),
                  range.location >= editable.range.location,
                  NSMaxRange(range) <= NSMaxRange(editable.range) else {
                NSSound.beep()
                return false
            }
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplying, let textView, !textView.hasMarkedText() else { return }
            let text = textView.string as NSString
            guard let editable = editableRange(at: textView.selectedRange().location, in: text) else { return }
            onEdit(editable.segment.key, text.substring(with: editable.range))
        }
    }
}

/// 版心按页宽居中，两侧留出纸面：宽度变了就重算左右边距。
/// 不改 `textContainerOrigin`：TextKit 2 滚动时按边距排版，改了原点版心会越滚越往右。
final class ScreenplayTranslationTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        centerTextContainer()
    }

    func centerTextContainer() {
        let width = textContainer?.size.width ?? 0
        let side = max(12, ((frame.width - width) / 2).rounded(.down))
        if abs(textContainerInset.width - side) > 0.5 {
            textContainerInset = NSSize(width: side, height: textContainerInset.height)
        }
    }
}
