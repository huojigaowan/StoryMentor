import PDFKit
import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Which sheets the 导出 window shows; the 文库 sets it, the window follows.
@MainActor
@Observable
final class LibraryExportCenter {
    static let shared = LibraryExportCenter()

    private(set) var target: LibraryExportTarget?
    /// Goes up with every 导出…, so the window reads the sheets again.
    private(set) var request = 0

    func show(_ target: LibraryExportTarget) {
        self.target = target
        request += 1
    }
}

/// Where 导出 keeps its choices, per Mac.
enum LibraryExportSettings {
    static let formatKey = "storymentor.library.exportFormat"
    static let textFormatKey = "storymentor.library.exportTextFormat"
    static let paperKey = "storymentor.library.exportPaper"
    static let customPaperKey = "storymentor.library.exportCustomPaper"
    static let authorKey = "storymentor.library.exportAuthor"
    static let darkPreviewKey = "storymentor.library.exportDarkPreview"

    static func styleKey(_ kind: LibraryExportStyle.Kind) -> String {
        "storymentor.library.exportStyle." + kind.rawValue
    }

    static func paper(id: String, custom: String) -> LibraryPaper {
        if id == LibraryPaper.customID, let data = custom.data(using: .utf8),
           let paper = try? JSONDecoder().decode(LibraryPaper.self, from: data) {
            return paper
        }
        return LibraryPaper.standard.first { $0.id == id } ?? .a4
    }

    /// The PDF/DOCX style and paper picked last, for 打印.
    @MainActor
    static func pages() -> (LibraryExportStyle, LibraryPaper) {
        let defaults = EditorPreferences.defaults
        let style = LibraryExportStyleStore.shared.style(defaults.string(forKey: styleKey(.pages)) ?? "", kind: .pages)
        let paper = paper(id: defaults.string(forKey: paperKey) ?? LibraryPaper.a4.id,
                          custom: defaults.string(forKey: customPaperKey) ?? "")
        return (style, paper)
    }
}

/// The 导出格式 popup: 文本 holds 纯文本, 富文本 and Markdown.
private enum LibraryExportChoice: String, CaseIterable, Identifiable {
    case text, html, epub, pdf, docx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: "文本"
        case .html: "HTML"
        case .epub: "ePub"
        case .pdf: "PDF"
        case .docx: "DOCX"
        }
    }
}

/// 导出, as Ulysses' export window: the format in the middle of the toolbar,
/// the style and paper under it, a preview of what will be written, and
/// 导出 on the right.
struct LibraryExportView: View {
    static let windowID = "library-export"

    @Environment(\.modelContext) private var context
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.colorScheme) private var colorScheme
    @State private var center = LibraryExportCenter.shared
    @State private var styles = LibraryExportStyleStore.shared

    @AppStorage(LibraryExportSettings.formatKey) private var formatRaw = LibraryExportFormat.pdf.rawValue
    @AppStorage(LibraryExportSettings.textFormatKey) private var textFormatRaw = LibraryExportFormat.plainText.rawValue
    @AppStorage(LibraryExportSettings.paperKey) private var paperID = LibraryPaper.a4.id
    @AppStorage(LibraryExportSettings.customPaperKey) private var customPaper = ""
    @AppStorage(LibraryExportSettings.styleKey(.pages)) private var pagesStyleID = LibraryExportStyle.swissKnife.id
    @AppStorage(LibraryExportSettings.styleKey(.html)) private var htmlStyleID = LibraryExportStyle.georgia.id
    @AppStorage(LibraryExportSettings.styleKey(.epub)) private var epubStyleID = LibraryExportStyle.epubDefault.id
    @AppStorage(LibraryExportSettings.authorKey) private var author = ""
    /// 阅读模式: the preview as a reader in dark mode sees it; nil follows the window.
    @AppStorage(LibraryExportSettings.darkPreviewKey) private var darkPreviewRaw = ""

    @State private var document: LibraryExport.Document?
    @State private var signature: [String] = []
    @State private var loadedRequest = -1
    @State private var bookTitle = ""
    @State private var cover: LibraryRichImage?
    @State private var photo: PhotosPickerItem?
    @State private var preview: LibraryExportPreview?
    @State private var previewKey: RenderKey?
    @State private var renderTask: Task<Void, Never>?
    @State private var showsOptions = false
    @State private var working = false
    @State private var problem: String?

    private var format: LibraryExportFormat {
        let stored = LibraryExportFormat(rawValue: formatRaw) ?? .pdf
        return stored.isText ? (LibraryExportFormat(rawValue: textFormatRaw) ?? .plainText) : stored
    }

    private var choice: LibraryExportChoice {
        switch format {
        case .plainText, .richText, .markdown, .markdownFolder: .text
        case .html: .html
        case .epub: .epub
        case .pdf: .pdf
        case .docx: .docx
        }
    }

    private var paper: LibraryPaper { LibraryExportSettings.paper(id: paperID, custom: customPaper) }

    private func style(_ kind: LibraryExportStyle.Kind) -> LibraryExportStyle {
        switch kind {
        case .pages: styles.style(pagesStyleID, kind: .pages)
        case .html: styles.style(htmlStyleID, kind: .html)
        case .epub: styles.style(epubStyleID, kind: .epub)
        }
    }

    private var options: LibraryExport.Options {
        LibraryExport.Options(style: style(format.styleKind ?? .pages), paper: paper,
                              book: LibraryEpub.Book(title: bookTitle, author: author, cover: cover))
    }

    private var isDarkPreview: Bool {
        switch darkPreviewRaw {
        case "dark": true
        case "light": false
        default: colorScheme == .dark
        }
    }

    private struct RenderKey: Equatable {
        var format: LibraryExportFormat
        var options: LibraryExport.Options
        var dark: Bool
        var signature: [String]
    }

    private var renderKey: RenderKey {
        RenderKey(format: format, options: options, dark: isDarkPreview, signature: signature)
    }

    var body: some View {
        previewArea
            .frame(minWidth: 600, maxWidth: .infinity, minHeight: 540, maxHeight: .infinity)
            .overlay(alignment: .top) { optionsButton.padding(.top, 10) }
            .overlay { if working { workingBadge } }
            .toolbar { toolbar }
            .navigationTitle(document.map { "导出 – \($0.sheets.count) 个文稿" } ?? "导出")
            .task(id: center.request) { load() }
            .onChange(of: renderKey) { render() }
            .onChange(of: format) { _, _ in reloadDocument(); render() }
            .onChange(of: photo) { _, item in loadPhoto(item) }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                refreshIfChanged()
            }
            .alert("没能导出", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("好", role: .cancel) { problem = nil }
            } message: {
                Text(problem ?? "")
            }
            .background {
                Button("关闭") { dismissWindow(id: Self.windowID) }
                    .keyboardShortcut("w", modifiers: .command)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                darkPreviewRaw = isDarkPreview ? "light" : "dark"
            } label: {
                Image(systemName: isDarkPreview ? "moon" : "sun.max")
            }
            .help("阅读模式：预览浅色或深色的阅读效果")
            .accessibilityLabel("阅读模式")
        }
        ToolbarItem(placement: .principal) {
            Picker("导出格式", selection: Binding(get: { choice }, set: choose)) {
                ForEach(LibraryExportChoice.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .help("导出格式")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            moreMenu
            Button("导出", action: export)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(document == nil || working)
        }
    }

    private func choose(_ item: LibraryExportChoice) {
        switch item {
        case .text:
            formatRaw = (LibraryExportFormat(rawValue: textFormatRaw) ?? .plainText).rawValue
        case .html: formatRaw = LibraryExportFormat.html.rawValue
        case .epub: formatRaw = LibraryExportFormat.epub.rawValue
        case .pdf: formatRaw = LibraryExportFormat.pdf.rawValue
        case .docx: formatRaw = LibraryExportFormat.docx.rawValue
        }
    }

    // MARK: Style, paper, book

    private var optionsTitle: String {
        switch format {
        case .plainText, .richText, .markdown, .markdownFolder: format.title
        case .pdf, .docx: "\(style(.pages).name) · \(paper.name)"
        case .html: style(.html).name
        case .epub: style(.epub).name
        }
    }

    private var optionsButton: some View {
        Button {
            showsOptions.toggle()
        } label: {
            Label(optionsTitle, systemImage: "gearshape")
                .interfaceFont(.callout)
        }
        .buttonStyle(.glass)
        .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
            optionsForm
                .padding(16)
        }
        .help(format.isText ? "文本格式" : "导出的样式")
    }

    @ViewBuilder
    private var optionsForm: some View {
        switch format {
        case .plainText, .richText, .markdown, .markdownFolder:
            Picker("文本格式", selection: Binding(get: { format }, set: { picked in
                textFormatRaw = picked.rawValue
                formatRaw = picked.rawValue
            })) {
                Text("纯文本").tag(LibraryExportFormat.plainText)
                Text("富文本").tag(LibraryExportFormat.richText)
                Text("Markdown").tag(LibraryExportFormat.markdown)
                Text("Markdown 文件夹（含附件）").tag(LibraryExportFormat.markdownFolder)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
        case .pdf, .docx:
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("样式").gridColumnAlignment(.trailing)
                    stylePicker(.pages, selection: $pagesStyleID)
                }
                GridRow {
                    Text("纸张尺寸")
                    paperPicker
                }
            }
        case .html:
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("样式").gridColumnAlignment(.trailing)
                    stylePicker(.html, selection: $htmlStyleID)
                }
            }
        case .epub:
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("样式").gridColumnAlignment(.trailing)
                    stylePicker(.epub, selection: $epubStyleID)
                }
                GridRow(alignment: .top) {
                    Text("封面")
                    coverWell
                }
                GridRow {
                    Text("标题")
                    TextField("标题", text: $bookTitle, prompt: Text(document?.title ?? "标题"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
                GridRow {
                    Text("作者")
                    TextField("作者", text: $author, prompt: Text("作者"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                }
            }
        }
    }

    private func stylePicker(_ kind: LibraryExportStyle.Kind, selection: Binding<String>) -> some View {
        Picker("样式", selection: Binding(get: { style(kind).id }, set: { selection.wrappedValue = $0 })) {
            ForEach(styles.styles(kind)) { item in
                Text(item.name).tag(item.id)
            }
        }
        .labelsHidden()
        .frame(width: 220)
    }

    private static let choosePaperTag = "choose-paper"

    private var paperPicker: some View {
        Picker("纸张尺寸", selection: Binding(get: { paper.id }, set: { picked in
            if picked == Self.choosePaperTag {
                choosePaper()
            } else {
                paperID = picked
            }
        })) {
            ForEach(LibraryPaper.standard) { item in
                Text(item.name).tag(item.id)
            }
            if paperID == LibraryPaper.customID {
                Text(paper.name).tag(LibraryPaper.customID)
            }
            Divider()
            Text("自定义…").tag(Self.choosePaperTag)
        }
        .labelsHidden()
        .frame(width: 220)
    }

    /// 自定义…: the system's page setup panel.
    private func choosePaper() {
        showsOptions = false
        let info = NSPrintInfo()
        info.paperSize = paper.size
        guard NSPageLayout().runModal(with: info) == NSApplication.ModalResponse.OK.rawValue else { return }
        var size = info.paperSize
        if info.orientation == .landscape, size.height > size.width { size = CGSize(width: size.height, height: size.width) }
        if let known = LibraryPaper.standard.first(where: { abs($0.width - size.width) < 1 && abs($0.height - size.height) < 1 }) {
            paperID = known.id
            return
        }
        let made = LibraryPaper.custom(width: Double(size.width), height: Double(size.height))
        if let data = try? JSONEncoder().encode(made) { customPaper = String(decoding: data, as: UTF8.self) }
        paperID = LibraryPaper.customID
    }

    /// 封面: 照片 or 文件, or an image pasted or dropped onto it.
    private var coverWell: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.quaternary.opacity(0.6))
            if let cover, let image = NSImage(data: cover.data) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button {
                    self.cover = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.hierarchical)
                        .interfaceFont(.title3)
                }
                .buttonStyle(.plain)
                .padding(6)
                .help("移除封面")
            } else {
                HStack(spacing: 0) {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Self.coverChoice("照片", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.plain)
                    .help("从“照片”中选取")
                    Divider().padding(.vertical, 18)
                    Button(action: chooseCoverFile) {
                        Self.coverChoice("文件", systemImage: "folder")
                    }
                    .buttonStyle(.plain)
                    .help("选择文件")
                }
            }
        }
        .frame(width: 220, height: 130)
        .focusable()
        .onPasteCommand(of: [.image, .fileURL]) { _ in pasteCover() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            return loadCover(from: url)
        }
        .help("将图片粘贴到此处以用作封面")
    }

    /// Nonisolated: PhotosPicker builds its label off the main actor.
    private nonisolated static func coverChoice(_ title: String, systemImage: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .interfaceFont(.title2)
            Text(title)
                .interfaceFont(.caption)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func chooseCoverFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.prompt = "用作封面"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = loadCover(from: url)
    }

    @discardableResult
    private func loadCover(from url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), NSImage(data: data) != nil else { return false }
        cover = LibraryRichImage(data: data, fileName: url.lastPathComponent)
        return true
    }

    private func pasteCover() {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first, loadCover(from: url) {
            return
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = board.data(forType: type), NSImage(data: data) != nil {
                cover = LibraryRichImage(data: data, fileName: type == .png ? "cover.png" : "cover.tiff")
                return
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), NSImage(data: data) != nil {
                cover = LibraryRichImage(data: data, fileName: "cover")
            }
            photo = nil
        }
    }

    // MARK: Preview

    @ViewBuilder
    private var previewArea: some View {
        switch preview {
        case .pages(let data, let complete):
            LibraryPDFPreview(data: data, dark: isDarkPreview)
                .overlay(alignment: .bottom) {
                    if !complete {
                        note("预览只显示前 \(LibraryExport.previewPages) 页，导出时写出全部。")
                    } else if format == .docx {
                        note("Word 文稿按同样的样式写出，分页由 Word 决定。")
                    }
                }
        case .web(let html, let complete):
            LibraryWebPreview(html: html, dark: isDarkPreview)
                .overlay(alignment: .bottom) {
                    if !complete { note("预览只显示开头一部分，导出时写出全部。") }
                }
        case .text(let string):
            LibraryTextPreview(text: NSAttributedString(string: string, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: isDarkPreview ? NSColor(white: 0.9, alpha: 1) : NSColor(white: 0.1, alpha: 1),
            ]), dark: isDarkPreview, showsPage: false)
        case .rich(let text):
            LibraryTextPreview(text: text.text, dark: isDarkPreview, showsPage: true)
        case nil:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .interfaceFont(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular, in: .capsule)
            .padding(12)
    }

    private var workingBadge: some View {
        ProgressView("正在导出…")
            .padding(20)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }

    // MARK: Loading and rendering

    private func load() {
        guard loadedRequest != center.request else { return }
        loadedRequest = center.request
        bookTitle = ""
        cover = nil
        reloadDocument()
        if document == nil, center.target != nil { problem = "要导出的文稿已经不在了。" }
    }

    private func reloadDocument() {
        guard let target = center.target else {
            document = nil
            return
        }
        document = LibraryExport.document(for: target, in: context, includingPortableAttachments: format == .markdownFolder)
        signature = currentSignature(of: target)
    }

    private func targetSheetIDs(of target: LibraryExportTarget) -> [UUID] {
        switch target {
        case .sheets(let chosen): return chosen
        case .group(let id):
            guard let group = LibraryStore.group(id, in: context) else { return [] }
            return (group.kind == .filter ? LibraryStore.sheets(matching: group, in: context) : group.manuscriptSheets).map(\.id)
        }
    }

    /// The sheets' ids and change times; a new signature reads them again.
    private func currentSignature(of target: LibraryExportTarget) -> [String] {
        targetSheetIDs(of: target).map { id in
            let stamp = LibraryStore.sheet(id, in: context)?.updatedAt.timeIntervalSinceReferenceDate ?? 0
            return "\(id.uuidString)@\(stamp)"
        }
    }

    /// An export may have stayed open while another window was editing its
    /// sources. Take the final snapshot from all relevant live editors.
    private func captureForExport() -> Bool {
        guard let target = center.target else { return false }
        do {
            if case .group(let id) = target, LibraryStore.group(id, in: context)?.kind == .filter {
                // Membership itself may depend on still-unpublished text.
                try LibraryEditorSync.publishOpenEditors()
            } else {
                try LibraryEditorSync.publishOpenEditors(sheetIDs: Set(targetSheetIDs(of: target)))
            }
            reloadDocument()
            return document != nil
        } catch {
            problem = "无法取得最新正文，未导出：\(error.localizedDescription)"
            return false
        }
    }

    private func refreshIfChanged() {
        guard let target = center.target, currentSignature(of: target) != signature else { return }
        reloadDocument()
    }

    private func render() {
        let key = renderKey
        guard key != previewKey else { return }
        renderTask?.cancel()
        guard let document else {
            preview = nil
            return
        }
        let format = key.format, options = key.options, dark = key.dark
        renderTask = Task {
            // Typing a title or an author waits for a pause.
            if previewKey != nil { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let made = await Task.detached(priority: .userInitiated) {
                LibraryExport.preview(document, format: format, options: options, dark: dark)
            }.value
            guard !Task.isCancelled else { return }
            preview = made
            previewKey = key
        }
    }

    // MARK: Writing

    private var fileTitle: String {
        if format == .epub, !bookTitle.isEmpty { return bookTitle }
        return document?.title ?? "导出"
    }

    private func export() {
        guard captureForExport() else { return }
        guard let document, let window = NSApp.keyWindow else { return }
        if format == .markdownFolder {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "导出到此文件夹"
            let name = LibraryMarkdownPackage.directoryName(for: fileTitle)
            panel.message = "将在所选位置新建“\(name)”文件夹，每篇文稿和附件分别保存。"
            let options = options
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let directory = panel.url else { return }
                let url = directory.appendingPathComponent(name, isDirectory: true)
                guard !FileManager.default.fileExists(atPath: url.path) else {
                    problem = "已存在“\(name)”文件夹，请选择其他位置或先为已有文件夹改名。"
                    return
                }
                Task { await write(document, format: .markdownFolder, options: options, to: url, thenClose: true) }
            }
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LibraryExport.fileName(fileTitle)
        panel.allowedContentTypes = [format.contentType(hasImages: !document.images.isEmpty)]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let format = format, options = options
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { await write(document, format: format, options: options, to: url, thenClose: true) }
        }
    }

    private func write(_ document: LibraryExport.Document, format: LibraryExportFormat, options: LibraryExport.Options,
                       to url: URL, thenClose: Bool) async {
        working = true
        defer { working = false }
        do {
            try await Task.detached(priority: .userInitiated) {
                try LibraryExport.write(document, format: format, options: options, to: url)
            }.value
            if thenClose { dismissWindow(id: Self.windowID) }
        } catch {
            problem = error.localizedDescription
        }
    }

    /// The export in a folder of its own under the temporary items, for
    /// 打开 and 共享.
    private func temporaryFile() async -> URL? {
        guard captureForExport() else { return nil }
        guard let document else { return nil }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("StoryMentor Export", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let type = format.contentType(hasImages: !document.images.isEmpty)
        let name = format == .markdownFolder ? LibraryMarkdownPackage.directoryName(for: fileTitle)
            : LibraryExport.fileName(fileTitle) + "." + (type.preferredFilenameExtension ?? "data")
        let url = folder.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            problem = error.localizedDescription
            return nil
        }
        await write(document, format: format, options: options, to: url, thenClose: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: 更多导出操作

    private var booksApp: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iBooksX") }

    private var moreMenu: some View {
        Menu {
            Button("使用“图书”打开") { open(with: booksApp) }
                .disabled(booksApp == nil || !(format == .epub || format == .pdf))
            Menu("打开") {
                ForEach(openers, id: \.self) { app in
                    Button {
                        open(with: app)
                    } label: {
                        Label {
                            Text(FileManager.default.displayName(atPath: app.path))
                        } icon: {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                        }
                    }
                }
                if !openers.isEmpty { Divider() }
                Button("其他…", action: openWithOther)
            }
            Divider()
            Button("共享…", action: share)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuIndicator(.hidden)
        .help("更多导出操作")
        .disabled(document == nil || working)
    }

    private var openers: [URL] {
        guard let document else { return [] }
        let type = format.contentType(hasImages: !document.images.isEmpty)
        return Array(NSWorkspace.shared.urlsForApplications(toOpen: type).prefix(12))
    }

    private func open(with app: URL?) {
        guard let app else { return }
        Task {
            guard let file = await temporaryFile() else { return }
            _ = try? await NSWorkspace.shared.open([file], withApplicationAt: app,
                                                  configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func openWithOther() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "打开"
        guard panel.runModal() == .OK, let app = panel.url else { return }
        open(with: app)
    }

    private func share() {
        Task {
            guard let file = await temporaryFile(), let window = NSApp.keyWindow, let view = window.contentView else { return }
            let picker = NSSharingServicePicker(items: [file])
            let anchor = NSRect(x: view.bounds.maxX - 120, y: view.bounds.maxY - 4, width: 1, height: 1)
            picker.show(relativeTo: anchor, of: view, preferredEdge: .minY)
        }
    }
}

// MARK: - Previews

/// Pages in a PDF view, one under the other, on a light or dark desk.
struct LibraryPDFPreview: NSViewRepresentable {
    let data: Data
    var dark = false

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displaysPageBreaks = true
        view.document = PDFDocument(data: data)
        context.coordinator.data = data
        apply(view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        apply(view)
        guard context.coordinator.data != data else { return }
        context.coordinator.data = data
        let page = view.currentPage.flatMap { view.document?.index(for: $0) } ?? 0
        view.document = PDFDocument(data: data)
        if let document = view.document, page > 0, page < document.pageCount, let target = document.page(at: page) {
            view.go(to: target)
        }
    }

    private func apply(_ view: PDFView) {
        view.backgroundColor = dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.9, alpha: 1)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var data = Data()
    }
}

/// A web page or a book's pages, as a browser or a reader lays them out.
/// Links do not lead away from the preview.
struct LibraryWebPreview: NSViewRepresentable {
    let html: String
    let dark: Bool

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        load(view, context: context)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.html != html else { return }
        load(view, context: context)
    }

    private func load(_ view: WKWebView, context: Context) {
        context.coordinator.html = html
        view.underPageBackgroundColor = dark ? NSColor(white: 0.12, alpha: 1) : .white
        view.loadHTMLString(html, baseURL: nil)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var html = ""

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            let isPage = navigationAction.navigationType == .other
                || navigationAction.request.url?.fragment != nil
            decisionHandler(isPage ? .allow : .cancel)
        }
    }
}

/// Text as it will be written: plain text in a fixed-width face, rich text
/// on a white page.
struct LibraryTextPreview: NSViewRepresentable {
    let text: NSAttributedString
    let dark: Bool
    let showsPage: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let textView = LibraryPreviewTextView.make()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = true
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.documentView = textView
        context.coordinator.textView = textView
        update(textView, scrollView: scrollView, context: context)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }
        update(textView, scrollView: scrollView, context: context)
    }

    private func update(_ textView: LibraryPreviewTextView, scrollView: NSScrollView, context: Context) {
        let desk = dark ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.97, alpha: 1)
        textView.backgroundColor = showsPage ? (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.9, alpha: 1)) : desk
        scrollView.backgroundColor = textView.backgroundColor
        textView.pageColor = .white
        textView.showsPage = showsPage
        textView.columnWidth = 620
        if context.coordinator.text !== text {
            context.coordinator.text = text
            textView.textStorage?.setAttributedString(text)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var textView: LibraryPreviewTextView?
        var text: NSAttributedString?
    }
}
