import AppKit
import Observation
import SwiftUI

/// The marks the 标记 menu and the markup bar write into the text.
enum LibraryMarkup: Hashable, Identifiable {
    case heading(Int)
    case raiseHeading, lowerHeading
    case strong, emphasis, code, highlight, delete, comment
    case link, image
    case unorderedList, orderedList, task, quote, commentBlock, codeBlock
    case divider, footnote, table
    case clear

    var id: String { title }

    var title: String {
        switch self {
        case .heading(1): "标题"
        case .heading(2): "小标题"
        case .heading(3): "副标题"
        case .heading(let level): "\(level - 2)级副标题"
        case .raiseHeading: "提高标题层级"
        case .lowerHeading: "降低标题层级"
        case .strong: "粗体"
        case .emphasis: "重点"
        case .code: "代码"
        case .highlight: "突出显示"
        case .delete: "修正"
        case .comment: "注释"
        case .link: "链接…"
        case .image: "图片…"
        case .unorderedList: "带虚线的列表"
        case .orderedList: "带数字的列表"
        case .task: "待办列表"
        case .quote: "引用块"
        case .commentBlock: "注释块"
        case .codeBlock: "代码块"
        case .divider: "分隔"
        case .footnote: "脚注"
        case .table: "表格"
        case .clear: "清除标记"
        }
    }

    /// The tag the chosen 标记 writes for this, when it is one of those.
    var markupMark: LibraryMarkupSet.Mark? {
        switch self {
        case .strong: .strong
        case .emphasis: .emphasis
        case .code: .code
        case .highlight: .highlight
        case .delete: .delete
        case .comment: .comment
        case .commentBlock: .commentBlock
        default: nil
        }
    }

    /// False when the chosen 标记 has no tag for this (Markdown has no 注释).
    var isAvailable: Bool {
        guard let mark = markupMark else { return true }
        return LibraryMarkupStore.shared.active.primary(mark) != nil
    }

    /// The mark as the bar shows it beside its name: “**”, “##”, “>”.
    var glyph: String {
        if let mark = markupMark { return LibraryMarkupStore.shared.active.primary(mark) ?? "" }
        switch self {
        case .heading(let level): return String(repeating: "#", count: level)
        case .link: return "[ ]"
        case .image: return "IMG"
        case .unorderedList: return "-"
        case .orderedList: return "1."
        case .task: return "[ ]"
        case .quote: return ">"
        case .codeBlock: return "``"
        case .divider: return "---"
        case .footnote: return "[^]"
        default: return ""
        }
    }

    /// Short names on the markup bar.
    var barTitle: String {
        switch self {
        case .unorderedList: "列表"
        case .link: "链接"
        default: title
        }
    }

    /// Paired marks around a selection, in the chosen 标记's tags.
    var inlineMarks: (open: String, close: String)? {
        guard let mark = markupMark, !mark.isLine, let tag = LibraryMarkupStore.shared.active.primary(mark) else {
            return nil
        }
        return (tag, tag)
    }

    /// The mark a line starts with.
    var linePrefix: String? {
        switch self {
        case .heading(let level): String(repeating: "#", count: level) + " "
        case .unorderedList: "- "
        case .orderedList: "1. "
        case .task: "- [ ] "
        case .quote: "> "
        case .commentBlock: LibraryMarkupStore.shared.active.primary(.commentBlock).map { $0 + " " }
        case .codeBlock: "`` "
        default: nil
        }
    }
}

/// Where the caret is, for the markup bar's suggestions.
enum LibraryMarkupContext: Equatable {
    case emptyLine, heading, paragraph, selection

    var suggestions: [LibraryMarkup] {
        switch self {
        case .emptyLine: [.heading(1), .unorderedList, .quote]
        case .heading: [.heading(2), .unorderedList, .quote]
        case .paragraph: [.strong, .link, .comment]
        case .selection: [.strong, .emphasis, .link]
        }
    }
}

/// One editor: the sheets it shows, its counts, and the commands the menus
/// and bars send to its text view.
@MainActor
@Observable
final class LibraryEditorSession {
    /// The sheets in the editor, one after another.
    var sheetIDs: [UUID] = [] {
        didSet { if oldValue != sheetIDs { caretSheetID = sheetIDs.first } }
    }
    /// The sheet the caret is in.
    private(set) var caretSheetID: UUID?
    /// All the sheets together.
    private(set) var statistics = TextStatistics()
    /// Each sheet on its own, as typed so far.
    private(set) var sheetStatistics: [UUID: TextStatistics] = [:]
    private(set) var selectionStatistics: TextStatistics?
    private(set) var context: LibraryMarkupContext = .emptyLine
    /// Where the caret is in its sheet, for 大纲's current heading.
    private(set) var caretLocation = 0
    /// The object draft currently being edited.
    var objectRequest: ObjectRequest?
    var objectEditError: String?
    @ObservationIgnored var pendingObjectImageURL: URL?

    struct ObjectRequest: Identifiable {
        let id = UUID()
        var object: LibraryTextObject
        let document: String
        let anchor: CGRect
        let editorID: ObjectIdentifier
    }

    @ObservationIgnored weak var textView: LibraryTextView?
    /// The editor's or the reading view's scroll view, for linked tabs.
    @ObservationIgnored weak var scrollView: NSScrollView?
    /// Writes what the open editor holds into the sheet now; `force` writes
    /// even text the editor already published.
    @ObservationIgnored var publishHandler: ((Bool) -> Void)?
    /// The 拉片 form in this tab writes its sheet here. Kept apart from
    /// `publishHandler`, which a closing text editor clears for itself.
    @ObservationIgnored var formPublishHandler: ((Bool) -> Void)?
    /// Which form set `formPublishHandler`; only that one clears it.
    @ObservationIgnored var formOwner: UUID?
    /// Where a sheet starts in the editor's text, while the editor is open.
    @ObservationIgnored var sheetStart: ((UUID) -> Int?)?
    /// The sheet holding a place in the editor's text, and where it starts.
    @ObservationIgnored var sheetLocator: ((Int) -> (id: UUID, start: Int)?)?
    /// Takes, right now, what the 文库 wrote into these sheets itself (分断).
    @ObservationIgnored var adoptHandler: (() -> Void)?
    @ObservationIgnored var aiCaptureHandler: (() throws -> LibraryAIEditorSnapshot)?
    @ObservationIgnored var aiCommitHandler: ((LibraryAIEditorCommit) throws -> String)?
    @ObservationIgnored var historyCommitHandler: ((LibraryDocumentRestoreCommit) throws -> String)?
    @ObservationIgnored var publicationError: String?
    /// The next editor to open here takes the keyboard (a new sheet).
    @ObservationIgnored var wantsFocus = false
    /// A heading to bring into view once the editor is up (大纲 in another pane).
    @ObservationIgnored var pendingReveal: (sheetID: UUID?, location: Int)?
    /// Told when the author scrolls, with how far down the text is (0…1).
    @ObservationIgnored var onScroll: ((CGFloat) -> Void)?
    @ObservationIgnored private var isFollowingScroll = false

    init() {}

    /// The sheet the 操作面板 shows: the one the caret is in.
    var sheetID: UUID? { caretSheetID ?? sheetIDs.first }

    func publishNow(force: Bool = false) {
        publishHandler?(force)
        formPublishHandler?(force)
    }

    /// The editor takes what was pushed for its sheets before anything reads
    /// its text again, so closing it never writes the older text back.
    func adoptNow() { adoptHandler?() }

    /// The selection in its own sheet's text (选择时分断).
    func selectionInSheet() -> (sheetID: UUID, range: NSRange)? {
        guard let textView else { return nil }
        let range = textView.selectedRange()
        guard let place = sheetLocator?(range.location) else { return nil }
        return (place.id, NSRange(location: range.location - place.start, length: range.length))
    }

    var isEditing: Bool { textView != nil && !sheetIDs.isEmpty }

    func update(statistics: TextStatistics, perSheet: [UUID: TextStatistics] = [:]) {
        if self.statistics != statistics { self.statistics = statistics }
        if !perSheet.isEmpty, sheetStatistics != perSheet { sheetStatistics = perSheet }
    }

    /// One sheet's counts: as typed when it is in this editor.
    func statistics(of sheetID: UUID) -> TextStatistics? {
        sheetIDs.count == 1 && sheetIDs.first == sheetID ? statistics : sheetStatistics[sheetID]
    }

    func updateSelection(_ statistics: TextStatistics?, context: LibraryMarkupContext, caret: Int,
                         sheetID: UUID? = nil) {
        if selectionStatistics != statistics { selectionStatistics = statistics }
        if self.context != context { self.context = context }
        if caretLocation != caret { caretLocation = caret }
        let caretSheet = sheetID ?? sheetIDs.first
        if caretSheetID != caretSheet { caretSheetID = caretSheet }
    }

    // MARK: Scrolling together

    /// How far down the text is shown, 0 at the top and 1 at the end.
    var scrollFraction: CGFloat {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        let room = document.frame.height - scrollView.contentView.bounds.height
        return room > 1 ? min(1, max(0, scrollView.contentView.bounds.minY / room)) : 0
    }

    /// A linked tab scrolled: follow it without telling anyone back.
    func follow(scrollFraction fraction: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let room = document.frame.height - scrollView.contentView.bounds.height
        guard room > 1 else { return }
        isFollowingScroll = true
        defer { isFollowingScroll = false }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: (room * fraction).rounded()))
        scrollView.reflectScrolledClipView(clip)
    }

    /// The scroll view moved.
    func didScroll() {
        guard !isFollowingScroll else { return }
        onScroll?(scrollFraction)
    }

    // MARK: Commands

    /// The text being shown.
    private var shownTextView: NSTextView? { textView }

    func focus() {
        guard let view = shownTextView else { return }
        view.window?.makeFirstResponder(view)
    }

    func showFind() {
        guard let view = shownTextView else { return }
        focus()
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.performTextFinderAction(item)
    }

    /// Puts the caret at `location` in `sheetID` (the first sheet when nil)
    /// and brings it into view (大纲, 反向链接). `flashes` marks the line a
    /// moment, as Obsidian's 大纲 does.
    func reveal(_ location: Int, in sheetID: UUID? = nil, flashes: Bool = false) {
        guard let textView else {
            pendingReveal = (sheetID, location)
            return
        }
        let offset = sheetID.flatMap { sheetStart?($0) } ?? 0
        let length = textView.textStorage?.length ?? 0
        let range = NSRange(location: min(max(0, offset + location), length), length: 0)
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
        if flashes { textView.flashLine(at: range.location) }
        focus()
    }

    func apply(_ markup: LibraryMarkup) {
        guard let textView, textView.isEditable, !textView.hasMarkedText() else { return }
        switch markup {
        case .link: requestObject(.link); return
        case .image: requestObject(.image); return
        case .footnote: requestObject(.footnote); return
        case .table: requestObject(.table); return
        default: break
        }
        LibraryMarkupEditor(textView: textView).apply(markup)
    }

    /// Where `range` shows, in the scroll view's coordinates with the origin
    /// at the top left, as SwiftUI lays out the editor.
    func anchorRect(for range: NSRange, in textView: NSTextView) -> CGRect {
        guard let window = textView.window, let scrollView = textView.enclosingScrollView else { return .zero }
        let screen = textView.firstRect(forCharacterRange: range, actualRange: nil)
        guard screen != .zero else { return .zero }
        let inWindow = window.convertFromScreen(screen)
        var rect = scrollView.convert(inWindow, from: nil)
        if !scrollView.isFlipped { rect.origin.y = scrollView.bounds.height - rect.maxY }
        return rect
    }

    /// 转换标记: the selected lines, or the whole sheet, rewritten from the
    /// tags of `source` into the chosen 标记's, as one undoable step.
    func convertMarkup(from source: LibraryMarkupSet) {
        guard let textView, textView.isEditable else { return }
        let text = textView.string as NSString
        let selection = textView.selectedRange()
        let range = selection.length > 0 ? text.lineRange(for: selection) : NSRange(location: 0, length: text.length)
        let original = text.substring(with: range)
        let converted = LibraryMarkupStore.shared.active.converting(original, from: source)
        guard converted != original else { return }
        LibraryMarkupEditor(textView: textView).replace(
            range, with: converted,
            selecting: selection.length > 0 ? NSRange(location: range.location, length: (converted as NSString).length)
                : NSRange(location: min(selection.location, (converted as NSString).length), length: 0),
            action: "转换标记")
    }

    /// Writes `text` at the selection as one undoable step (插入, AI 采用).
    func insert(_ text: String, action: String) {
        guard let textView, textView.isEditable else { return }
        let range = textView.selectedRange()
        LibraryMarkupEditor(textView: textView).replace(
            range, with: text, selecting: NSRange(location: range.location + (text as NSString).length, length: 0),
            action: action)
    }
}

/// Text edits for marks. Every change goes through the text view's own
/// change methods, so it is one native undo step and restyles at once.
@MainActor
struct LibraryMarkupEditor {
    let textView: NSTextView

    private var text: NSString { textView.string as NSString }

    func replace(_ range: NSRange, with string: String, selecting selection: NSRange, action: String) {
        guard textView.shouldChangeText(in: range, replacementString: string) else { return }
        textView.textStorage?.replaceCharacters(in: range, with: string)
        textView.didChangeText()
        let length = text.length
        let location = min(selection.location, length)
        textView.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        textView.undoManager?.setActionName(action)
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    func apply(_ markup: LibraryMarkup) {
        guard markup.isAvailable else { return }
        if let marks = markup.inlineMarks {
            wrap(open: marks.open, close: marks.close, action: markup.title)
            return
        }
        switch markup {
        case .heading, .unorderedList, .orderedList, .task, .quote, .commentBlock:
            setLinePrefix(markup.linePrefix ?? "", action: markup.title)
        case .codeBlock:
            let range = textView.selectedRange()
            if range.length > 0 {
                let selected = text.substring(with: range)
                let block = "```\n" + selected + (selected.hasSuffix("\n") ? "" : "\n") + "```"
                replace(range, with: block, selecting: NSRange(location: range.location + 4, length: (selected as NSString).length),
                        action: markup.title)
            } else {
                setLinePrefix(markup.linePrefix ?? "", action: markup.title)
            }
        case .raiseHeading, .lowerHeading:
            shiftHeading(by: markup == .raiseHeading ? -1 : 1, action: markup.title)
        case .divider:
            insertBlock("---", action: markup.title)
        case .table:
            insertBlock("| 标题 | 标题 | 标题 |\n| --- | --- | --- |\n|  |  |  |", action: markup.title)
        case .footnote:
            let range = textView.selectedRange()
            let note = range.length > 0 ? text.substring(with: range) : "脚注"
            replace(range, with: "[^\(note)]",
                    selecting: NSRange(location: range.location + 2, length: (note as NSString).length), action: markup.title)
        case .clear:
            clearMarks()
        default:
            break
        }
    }

    /// Wraps the selection in a pair of marks, or takes them off when the
    /// selection is already wrapped. With no selection the caret lands between them.
    private func wrap(open: String, close: String, action: String) {
        let range = textView.selectedRange()
        let openLength = (open as NSString).length, closeLength = (close as NSString).length
        let selected = text.substring(with: range)
        if range.location >= openLength, NSMaxRange(range) + closeLength <= text.length,
           text.substring(with: NSRange(location: range.location - openLength, length: openLength)) == open,
           text.substring(with: NSRange(location: NSMaxRange(range), length: closeLength)) == close {
            let outer = NSRange(location: range.location - openLength, length: range.length + openLength + closeLength)
            replace(outer, with: selected, selecting: NSRange(location: outer.location, length: range.length), action: action)
            return
        }
        if selected.hasPrefix(open), selected.hasSuffix(close), range.length >= openLength + closeLength {
            let inner = (selected as NSString).substring(with: NSRange(location: openLength,
                                                                       length: range.length - openLength - closeLength))
            replace(range, with: inner, selecting: NSRange(location: range.location, length: (inner as NSString).length),
                    action: action)
            return
        }
        replace(range, with: open + selected + close,
                selecting: NSRange(location: range.location + openLength, length: range.length), action: action)
    }

    /// Gives each selected line `prefix` in place of its block mark; lines
    /// that already carry it lose it.
    private func setLinePrefix(_ prefix: String, action: String) {
        let selection = textView.selectedRange()
        let lines = text.lineRange(for: selection)
        let original = text.substring(with: lines)
        var parts = original.components(separatedBy: "\n")
        let endsWithBreak = original.hasSuffix("\n")
        if endsWithBreak { parts.removeLast() }
        let allHavePrefix = !parts.isEmpty && parts.allSatisfy { $0.hasPrefix(prefix) }
        var caretShift = 0
        for (index, part) in parts.enumerated() {
            let stripped = Self.removingBlockMark(part)
            let replaced = allHavePrefix ? stripped : prefix + stripped
            if index == 0 { caretShift = (replaced as NSString).length - (part as NSString).length }
            parts[index] = replaced
        }
        var result = parts.joined(separator: "\n")
        if endsWithBreak { result += "\n" }
        let newSelection: NSRange
        if parts.count <= 1 && selection.length == 0 {
            let lineStart = lines.location
            let firstLength = parts.first.map { ($0 as NSString).length } ?? 0
            let location = min(max(lineStart, selection.location + caretShift), lineStart + firstLength)
            newSelection = NSRange(location: location, length: 0)
        } else {
            newSelection = NSRange(location: lines.location, length: (result as NSString).length - (endsWithBreak ? 1 : 0))
        }
        replace(lines, with: result, selecting: newSelection, action: action)
    }

    /// The line without its heading, list, quote, comment or code mark.
    static func removingBlockMark(_ line: String) -> String {
        let text = line as NSString
        guard let block = MarkdownXL.blocks(in: text).first else { return line }
        switch block.kind {
        case .heading:
            // Closing #s go with the opening ones; a line break stays.
            return text.substring(with: block.contentRange) + text.substring(from: NSMaxRange(block.range))
        case .unorderedList, .orderedList, .task, .quote, .code:
            return text.substring(from: block.markerRange.length)
        case .commentBlock:
            let prefix = LibraryMarkupRegistry.active.commentPrefix(at: 0, in: text) ?? ""
            let trimmed = line.dropFirst(prefix.count)
            return String(trimmed.first == " " ? trimmed.dropFirst() : trimmed)
        default:
            return line
        }
    }

    private func shiftHeading(by delta: Int, action: String) {
        let lines = text.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0))
        let line = text.substring(with: lines)
        guard let level = MarkdownXL.headingLevel(line) else {
            if delta < 0 { setLinePrefix("###### ", action: action) }
            return
        }
        let next = level + delta
        let stripped = Self.removingBlockMark(line)
        let replaced = next < 1 ? "# " + stripped : (next > 6 ? stripped : String(repeating: "#", count: next) + " " + stripped)
        let caret = textView.selectedRange().location - lines.location
        let shift = (replaced as NSString).length - (line as NSString).length
        replace(lines, with: replaced,
                selecting: NSRange(location: lines.location + max(0, caret + shift), length: 0), action: action)
    }

    /// A block on its own lines at the caret.
    private func insertBlock(_ block: String, action: String) {
        let range = textView.selectedRange()
        let lineStart = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        let atLineStart = range.location == lineStart
        let before = atLineStart ? "" : "\n"
        let insertion = before + block + "\n"
        replace(range, with: insertion,
                selecting: NSRange(location: range.location + (insertion as NSString).length, length: 0), action: action)
    }

    /// Takes every inline mark off the selection, keeping what a reader sees.
    private func clearMarks() {
        let range = textView.selectedRange()
        guard range.length > 0 else { return }
        let lines = text.substring(with: range).components(separatedBy: "\n")
        let cleared = lines.map { MarkdownXL.plainInline(Self.removingBlockMark($0)) }.joined(separator: "\n")
        replace(range, with: cleared, selecting: NSRange(location: range.location, length: (cleared as NSString).length),
                action: LibraryMarkup.clear.title)
    }
}

/// Keeps two editors on the same sheet in step: each publishes what it
/// wrote; the other takes it over. The model is written from the editors,
/// never read back into an open one, so a failed save cannot undo typing.
@MainActor
@Observable
final class LibraryEditorSync {
    static let shared = LibraryEditorSync()
    private static let openEditors = NSHashTable<LibraryEditorSession>.weakObjects()

    static func register(_ editor: LibraryEditorSession) { openEditors.add(editor) }
    static func unregister(_ editor: LibraryEditorSession) { openEditors.remove(editor) }

    /// Termination must not mistake the committed-only recovery snapshot for
    /// the entire live buffer. Let the author finish or cancel IME composition.
    static func requireCommittedInputBeforeTermination() throws {
        guard !openEditors.allObjects.contains(where: { $0.textView?.hasMarkedText() == true }) else {
            throw WorkbenchError.message("文库中仍有尚未确认的输入文字。请完成或取消输入法组字后，再退出。")
        }
    }

    /// Capture/backup callers must publish open native buffers before reading
    /// database values. Weak registration does not keep a closed window alive.
    static func publishOpenEditors(sheetIDs: Set<UUID>? = nil) throws {
        let editors = openEditors.allObjects.filter { editor in
            (editor.isEditing || editor.formPublishHandler != nil)
                && (sheetIDs == nil || !Set(editor.sheetIDs).isDisjoint(with: sheetIDs!))
        }
        for editor in editors {
            editor.publicationError = nil
            editor.publishNow(force: true)
            if let error = editor.publicationError { throw WorkbenchError.message(error) }
        }
    }
    struct Change: Equatable {
        let text: String
        let origin: UUID
        let serial: Int

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.serial == rhs.serial && lhs.origin == rhs.origin
                && (lhs.text as NSString).isEqual(to: rhs.text)
        }
    }

    private(set) var changes: [UUID: Change] = [:]
    @ObservationIgnored private var serial = 0

    func publish(_ text: String, sheet: UUID, origin: UUID) {
        serial += 1
        changes[sheet] = Change(text: text, origin: origin, serial: serial)
    }

    func latest(for sheet: UUID?) -> Change? {
        sheet.flatMap { changes[$0] }
    }

    func forget(_ sheet: UUID) {
        changes[sheet] = nil
    }
}
