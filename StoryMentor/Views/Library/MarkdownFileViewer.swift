import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Markdown files opened from the Finder (打开方式 › 剧本工作室): each in a
/// window of its own, shown as the 文库 shows a sheet, read only. The file
/// is not imported and never written; opening it again reads it again.
@MainActor
enum MarkdownFileWindows {
    private static var controllers: [URL: MarkdownFileWindowController] = [:]
    /// Where the next new window's top left goes, each a step down from the last.
    private static var cascadePoint: NSPoint?

    static func open(_ urls: [URL]) {
        for url in urls where url.isFileURL { open(url.standardizedFileURL) }
    }

    private static func open(_ url: URL) {
        let file: MarkdownFile
        do {
            file = try MarkdownFile(url: url)
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法打开“\(url.lastPathComponent)”"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
            return
        }
        if let controller = controllers[url] {
            controller.show(file)
            return
        }
        let controller = MarkdownFileWindowController(file: file)
        controller.onClose = { controllers[url] = nil }
        controllers[url] = controller
        if let window = controller.window {
            if cascadePoint == nil { window.center() }
            cascadePoint = window.cascadeTopLeft(from: cascadePoint ?? .zero)
        }
        controller.show(file)
    }
}

/// One reading of a file.
struct MarkdownFile: Identifiable {
    /// A new one for each reading: the editor shows it as a sheet of its own.
    let id = UUID()
    let url: URL
    let text: String

    init(url: URL) throws {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            ?? UTType(filenameExtension: url.pathExtension)
        guard type?.conforms(to: .plainText) == true else {
            throw WorkbenchError.message("剧本工作室只能查看 Markdown 和纯文本文稿。")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw WorkbenchError.message("读取文件失败：\(error.localizedDescription)")
        }
        guard let text = try? LogicAuditService.decodePlainText(data) else {
            throw WorkbenchError.message("无法识别文件的文字编码。请另存为 UTF-8 后再打开。")
        }
        self.url = url
        self.text = text
    }
}

private final class MarkdownFileWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let hosting: NSHostingController<MarkdownFileWindowContent>

    init(file: MarkdownFile) {
        hosting = NSHostingController(rootView: MarkdownFileWindowContent(file: file))
        hosting.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: hosting)
        window.setContentSize(NSSize(width: 960, height: 820))
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ file: MarkdownFile) {
        hosting.rootView = MarkdownFileWindowContent(file: file)
        window?.title = file.url.lastPathComponent
        window?.subtitle = "只读"
        window?.representedURL = file.url
        showWindow(nil)
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
}

/// The window's content in the settings every window of the app reads.
private struct MarkdownFileWindowContent: View {
    let file: MarkdownFile

    var body: some View {
        MarkdownFileViewer(file: file)
            .frame(minWidth: 480, minHeight: 360)
            .interfaceTypographyPreferences()
            .writingToolsBehavior(.disabled)
            .defaultAppStorage(AppRuntime.usesIsolatedData
                ? UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview")!
                : .standard)
    }
}

/// A file's text in the 文库's editor, with the 文库's theme and type, not
/// editable: marks are hidden and tables drawn as they are in a sheet.
private struct MarkdownFileViewer: View {
    let file: MarkdownFile

    @Environment(\.colorScheme) private var colorScheme
    @State private var session = LibraryEditorSession()
    /// Its own: nothing it holds reaches the 文库's sheets.
    @State private var sync = LibraryEditorSync()

    @AppStorage(EditorPreferences.themeKey) private var themeID = EditorTheme.fallbackID
    @AppStorage(EditorPreferences.alwaysLightThemeKey) private var alwaysLightTheme = false
    @AppStorage(EditorPreferences.caretKey) private var caretUsesTextColor = false
    @AppStorage(EditorPreferences.fontNameKey) private var fontName = ""
    @AppStorage(EditorPreferences.fontSizeKey) private var fontSize = EditorPreferences.defaultFontSize
    @AppStorage(EditorPreferences.lineHeightKey) private var lineHeight = EditorPreferences.defaultLineHeight
    @AppStorage(EditorPreferences.paragraphSpacingKey) private var paragraphSpacing = 0.0
    @AppStorage(EditorPreferences.firstLineIndentKey) private var firstLineIndent = 0.0
    @AppStorage(EditorPreferences.lineWidthKey) private var lineWidth = EditorPreferences.defaultLineWidth
    @AppStorage(EditorPreferences.paragraphNumbersKey) private var paragraphNumbers = false
    @AppStorage(EditorPreferences.pageBackgroundKey) private var pageBackground = false

    private var style: LibraryTextStyle {
        LibraryTextStyle(theme: EditorThemeStore.shared.theme(themeID),
                         isDark: EditorPreferences.usesDarkTheme(colorScheme: colorScheme, alwaysLight: alwaysLightTheme),
                         fontName: fontName, fontSize: CGFloat(fontSize), lineHeight: CGFloat(lineHeight),
                         paragraphSpacing: CGFloat(paragraphSpacing), firstLineIndent: CGFloat(firstLineIndent),
                         lineWidth: CGFloat(lineWidth), markup: LibraryMarkupStore.shared.active,
                         caretUsesTextColor: caretUsesTextColor,
                         // Images beside the file are outside what the app may read.
                         imagePreviewLines: 0)
    }

    var body: some View {
        LibraryTextEditor(
            segments: [LibraryTextEditor.Segment(sheetID: file.id, text: LibraryTextEditor.cleaned(file.text))],
            style: style,
            options: LibraryEditorOptions(paragraphNumbers: paragraphNumbers, pageBackground: pageBackground),
            isEditable: false, session: session, sync: sync,
            linkTitles: { _ in [] },
            onPublish: { _, _, _ in },
            onFocus: {},
            onOpenLink: { target in
                guard case .address(let address) = target, let url = URL(string: address),
                      let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return }
                NSWorkspace.shared.open(url)
            })
        .id(file.id)
    }
}
