import AppKit
import ImageIO
import SwiftUI
import Synchronization

/// Where a ⌘-click on a link leads.
enum LibraryLinkTarget: Equatable {
    case sheet(String)
    case address(String)
    case tag(String)
}

/// Where the editor finds images, and where pasted or dropped files go.
struct LibraryAttachmentSource {
    /// The bytes behind an image address: an attachment, or a file on disk.
    var imageData: (String) -> Data?
    /// Keeps pasted or dropped images and files with the sheet; returns the
    /// Markdown pointing at them, nil when there was nothing to keep, or an
    /// empty string when everything was refused.
    var importItems: (NSPasteboard, UUID) -> String?
    /// A sheet card dropped on the text: its `[[双链]]`.
    var linkToSheet: (UUID) -> String?

    static let none = LibraryAttachmentSource(imageData: { _ in nil }, importItems: { _, _ in nil },
                                              linkToSheet: { _ in nil })
}

/// The 文库 editor's text view: TextKit 2, a centred column of the author's
/// line width, heading marks hanging in the margin left of it.
final class LibraryTextView: NSTextView {
    static let verticalInset: CGFloat = 56

    var columnWidth: CGFloat = 640 { didSet { if oldValue != columnWidth { updateInsets() } } }
    var gutter: CGFloat = 45 { didSet { if oldValue != gutter { updateInsets() } } }
    /// Sheet titles for `[[` completion, best first.
    var linkTitles: ((String) -> [String])?
    /// ⌘-click at a character; true when it opened something.
    var onCommandClick: ((Int) -> Bool)?
    var onFocus: (() -> Void)?
    var onBlur: (() -> Void)?
    /// Images and files pasted or dropped at `range`; the Markdown to write there.
    var onImport: ((NSPasteboard, NSRange) -> String?)?
    var objectRenderer: LibraryObjectRenderer?
    var onEditObject: ((LibraryTextObject) -> Void)?
    var onObjectInput: ((String) -> Void)?
    var isReplacingObject = false

    /// How the text is shown: these only draw, never lay out again.
    var options = LibraryEditorOptions() { didSet { if oldValue != options { needsDisplay = true } } }
    /// The theme's page colour; the text view's own background is the room
    /// around the page when 显示页面背景 is on.
    var pageColor: NSColor = .textBackgroundColor { didSet { needsDisplay = true } }
    var markColor: NSColor = .tertiaryLabelColor
    var bodyFontSize: CGFloat = 15
    /// The band behind the caret's line (突出显示 › 行).
    var lineFocusColor: NSColor = .clear
    /// The room a table has changed: its rows are set again.
    var onTableWidthChange: (() -> Void)?
    private var tableWidthChanged = false
    private var viewportRefreshScheduled = false
    private var windowObservers: [NSObjectProtocol] = []

    /// What every line of the text is, read once and kept with each edit.
    private var blockMap = MarkdownBlockMap()
    /// The lines whose blocks edits changed since the editor last asked.
    private var changedBlocks: NSRange?
    /// Characters changed: their range as it is now, and how much longer the text got.
    var onCharactersEdited: ((NSRange, Int) -> Void)?
    /// Where counting paragraphs can resume, every 256 lines: a line, and
    /// the number its paragraph would take. An edit drops the ones after it,
    /// so numbering the lines on screen never reads the whole of a long text.
    private var checkpoints: [(line: Int, next: Int)] = [(0, 1)]
    private var flash: (location: Int, start: Date)?
    private var flashTask: Task<Void, Never>?

    static func make(text: String = "") -> LibraryTextView {
        let content = NSTextContentStorage()
        // Seed storage before a view/selection exists. Setting NSTextView.string
        // during makeNSView can synchronously deactivate the IME, spin its run
        // loop, and reenter the SwiftUI graph that is still creating this view.
        content.textStorage = NSTextStorage(string: text)
        let manager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.textContainer = container
        content.addTextLayoutManager(manager)
        let view = LibraryTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container)
        view.writingToolsBehavior = NSWritingToolsBehavior.none
        view.isAutomaticTextCompletionEnabled = false
        NotificationCenter.default.addObserver(view, selector: #selector(storageDidProcessEditing(_:)),
                                               name: NSTextStorage.didProcessEditingNotification, object: view.textStorage)
        return view
    }

    @objc private func storageDidProcessEditing(_ notification: Notification) {
        guard let storage = textStorage, storage.editedMask.contains(.editedCharacters) else { return }
        let edited = storage.editedRange, delta = storage.changeInLength
        if blockMap.isRead {
            let changed = blockMap.edited(edited, changeInLength: delta, in: storage.mutableString).range
            if let earlier = changedBlocks {
                // Earlier changes move with this edit; what it replaced maps to its end.
                let replacedEnd = NSMaxRange(edited) - delta
                func moved(_ location: Int) -> Int {
                    location <= edited.location ? location
                        : (location >= replacedEnd ? location + delta : NSMaxRange(edited))
                }
                let start = moved(earlier.location)
                changedBlocks = NSUnionRange(NSRange(location: start, length: max(0, moved(NSMaxRange(earlier)) - start)),
                                             changed)
            } else {
                changedBlocks = changed
            }
        }
        let line = blockMap.isRead ? blockMap.line(at: max(0, edited.location - 1)) : 0
        if let index = checkpoints.firstIndex(where: { $0.line > line }) {
            checkpoints.removeSubrange(index...)
        }
        if !blockMap.isRead { checkpoints = [(0, 1)] }
        onCharactersEdited?(edited, delta)
    }

    /// The map of the text's blocks, read when first asked for, and again
    /// when the markup changed.
    private var currentBlockMap: MarkdownBlockMap? {
        guard let storage = textStorage else { return nil }
        let markup = LibraryMarkupRegistry.active
        if !blockMap.isRead || blockMap.length != storage.length || blockMap.markup?.set != markup.set {
            blockMap.read(storage.mutableString, markup: markup)
            checkpoints = [(0, 1)]
        }
        return blockMap
    }

    /// The blocks of the lines `range` touches, read from the map; with
    /// `wholeTables` the rest of the tables they are in as well.
    func blocks(in range: NSRange, wholeTables: Bool = false) -> [MarkdownXL.Block] {
        currentBlockMap?.blocks(in: range, wholeTables: wholeTables) ?? []
    }

    /// The line holding `location`.
    func block(at location: Int) -> MarkdownXL.Block? {
        currentBlockMap?.block(at: location)
    }

    /// Each table's lines.
    func tableRanges() -> [NSRange] {
        currentBlockMap?.tableRanges() ?? []
    }

    /// Whether the line holding `location` is code, or a fence around it.
    func isCode(at location: Int) -> Bool {
        currentBlockMap?.isCode(at: location) ?? false
    }

    /// The lines whose blocks edits changed since the last call: what has to
    /// be styled again besides the edited lines (a fence opened above a long
    /// stretch, a line that became a table's row).
    func takeChangedBlocks() -> NSRange? {
        defer { changedBlocks = nil }
        return changedBlocks
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(newSize.width - frame.width) >= 1
        super.setFrameSize(newSize)
        updateInsets()
        if widthChanged, !inLiveResize { scheduleViewportRefresh() }
    }

    /// The column and its gutters sit in the middle; a narrow window keeps a margin.
    func updateInsets() {
        let container = columnWidth + 2 * gutter
        let horizontal = max(16, ((bounds.width - container) / 2).rounded(.down))
        let inset = NSSize(width: horizontal, height: Self.verticalInset)
        if textContainerInset != inset { textContainerInset = inset }
        updateTableWidth()
    }

    /// A narrow pane gives a table less room than the column.
    private func updateTableWidth() {
        guard let renderer = objectRenderer else { return }
        let room = (bounds.width - 2 * textContainerInset.width - 2 * gutter).rounded(.down)
        let width = max(80, min(columnWidth, room))
        guard abs(renderer.tableWidth - width) >= 1 else { return }
        renderer.tableWidth = width
        tableWidthChanged = true
        if !inLiveResize { applyTableWidth() }
    }

    private func applyTableWidth() {
        guard tableWidthChanged else { return }
        tableWidthChanged = false
        onTableWidthChange?()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        applyTableWidth()
        refreshViewport()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers = []
        guard let newWindow else { return }
        for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: newWindow,
                                                                          queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshViewport() }
            })
        }
    }

    private func scheduleViewportRefresh() {
        guard !viewportRefreshScheduled else { return }
        viewportRefreshScheduled = true
        Task { @MainActor [weak self] in
            self?.viewportRefreshScheduled = false
            self?.refreshViewport()
        }
    }

    /// Lays out what is on screen again after the window changed size all
    /// at once (entering or leaving full screen): TextKit could otherwise
    /// keep only the caret's paragraph laid out until the next scroll.
    func refreshViewport() {
        guard window != nil, let manager = textLayoutManager else { return }
        manager.textViewportLayoutController.layoutViewport()
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onBlur?() }
        return accepted
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let chip = textObject(at: point).flatMap { $0.kind.isAtomic ? $0 : nil }
        if event.modifierFlags.contains(.command), let onCommandClick {
            if onCommandClick(chip?.range.location ?? characterIndexForInsertion(at: point)) { return }
        }
        // A double click on an image or footnote opens it; on words, a link's
        // or a table cell's, it selects a word as anywhere else.
        if event.clickCount == 2, let chip {
            setSelectedRange(chip.range)
            onEditObject?(chip)
            return
        }
        super.mouseDown(with: event)
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        // NSNotFound tells AppKit to replace the active marked range on IME
        // commit. Substituting the caret would leave the phonetic text behind.
        let adjusted = hasMarkedText() ? replacementRange
            : (undoManager?.isUndoing == true || undoManager?.isRedoing == true ? range
                : (range.length == 0 ? objectSelection(range, from: selectedRange()) : expandedObjectRange(range)))
        super.insertText(insertString, replacementRange: adjusted)
        let inserted = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
        if !hasMarkedText(), !isReplacingObject, undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            onObjectInput?(inserted)
        }
    }

    override func deleteBackward(_ sender: Any?) {
        if deleteInTable(backward: true) || deleteTextObject(backward: true) { return }
        super.deleteBackward(sender)
    }

    override func deleteForward(_ sender: Any?) {
        if deleteInTable(backward: false) || deleteTextObject(backward: false) { return }
        super.deleteForward(sender)
    }

    override func insertTab(_ sender: Any?) {
        if moveToTableCell(forward: true) { return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if moveToTableCell(forward: false) { return }
        super.insertBacktab(sender)
    }

    override func insertNewline(_ sender: Any?) {
        if insertTableNewline() { return }
        if !hasMarkedText(), selectedRange().length > 0,
           let object = textObject(at: selectedRange().location), object.range == selectedRange() {
            onEditObject?(object)
            return
        }
        super.insertNewline(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        if let object = textObject(at: convert(event.locationInWindow, from: nil)) {
            let item = NSMenuItem(title: "编辑\(object.kind.editorTitle)…", action: #selector(editSelectedTextObject(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSValue(range: object.range)
            menu.insertItem(item, at: 0)
        }
        let copy = NSMenuItem(title: "复制为 Markdown", action: #selector(copyObjectMarkdown(_:)), keyEquivalent: "")
        copy.target = self
        menu.addItem(copy)
        return menu
    }

    /// The text changed; drawing that depends on it is worked out again.
    // MARK: [[ completion

    /// After an open `[[` on the caret's line: the title typed so far.
    var linkPartialRange: NSRange? {
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        let text = string as NSString
        let lineStart = text.lineRange(for: NSRange(location: caret.location, length: 0)).location
        let before = text.substring(with: NSRange(location: lineStart, length: caret.location - lineStart)) as NSString
        let open = before.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound else { return nil }
        let typed = before.substring(from: NSMaxRange(open))
        guard !typed.contains("]"), !typed.contains("|") else { return nil }
        return NSRange(location: lineStart + NSMaxRange(open), length: caret.location - lineStart - NSMaxRange(open))
    }

    override var rangeForUserCompletion: NSRange {
        linkPartialRange ?? super.rangeForUserCompletion
    }

    override func completions(forPartialWordRange charRange: NSRange,
                              indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        if let partial = linkPartialRange, partial == charRange, let linkTitles {
            let titles = linkTitles((string as NSString).substring(with: charRange))
            index.pointee = titles.isEmpty ? -1 : 0
            return titles.isEmpty ? nil : titles
        }
        return super.completions(forPartialWordRange: charRange, indexOfSelectedItem: index)
    }

    override func insertCompletion(_ word: String, forPartialWordRange charRange: NSRange,
                                   movement: Int, isFinal flag: Bool) {
        let isLink = linkPartialRange == charRange || (linkPartialRange?.location == charRange.location)
        guard isLink, flag, movement != NSTextMovement.cancel.rawValue else {
            super.insertCompletion(word, forPartialWordRange: charRange, movement: movement, isFinal: flag)
            return
        }
        let text = string as NSString
        let end = NSMaxRange(charRange)
        let closed = end + 2 <= text.length && text.substring(with: NSRange(location: end, length: 2)) == "]]"
        super.insertCompletion(closed ? word : word + "]]", forPartialWordRange: charRange,
                               movement: movement, isFinal: flag)
    }

    /// The theme colours the text; a colour picked for a theme in 设置 must
    /// not reach the sheet, which AppKit sends to the focused text as well.
    override func changeColor(_ sender: Any?) {}

    // MARK: Pasting and dropping

    /// Files and pictures come in as attachments; text stays text.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        guard onImport != nil else { return [Self.objectPasteboardType] + super.readablePasteboardTypes }
        var types: [NSPasteboard.PasteboardType] = [Self.objectPasteboardType, .fileURL]
        types += super.readablePasteboardTypes.filter { $0 != .fileURL }
        types += [.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")]
        return types
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == Self.objectPasteboardType {
            // Into a grid's cell goes the readable text, its line breaks
            // written <br>, so the table stays a table.
            if pboard.string(forType: .string) != nil, tableRow(at: selectedRange().location)?.isGrid == true {
                return super.readSelection(from: pboard, type: .string)
            }
            return pasteTextObjects(from: pboard)
        }
        if type == .string, let string = pboard.string(forType: .string),
           string.hasPrefix(LibraryGroupDrag.prefix) || string.hasPrefix(LibraryTabDrag.prefix) {
            // A sidebar group or a tab dropped on the text: nothing to write.
            return false
        }
        if let onImport, isEditable {
            let range = rangeForUserTextChange
            let takesFiles = type == .fileURL || type == .png || type == .tiff
                || type.rawValue == "public.jpeg" || type.rawValue == "public.heic"
            let isSheetCard = type == .string
                && (pboard.string(forType: .string)?.hasPrefix(LibrarySheetDrag.prefix) ?? false)
            if (takesFiles || isSheetCard), range.location != NSNotFound, let markdown = onImport(pboard, range) {
                // Empty: the files were refused and the author told why; nothing goes in.
                if !markdown.isEmpty { insertText(markdown, replacementRange: range) }
                return true
            }
        }
        // A table copied from an AI chat page comes with its rows broken;
        // AppKit's own paste takes the mended text, so undo stays native.
        // AppKit may ask for the text under an older type name, or for the
        // page's HTML, so the plain text is looked at whatever was asked.
        let isFile = type == .fileURL || type == .png || type == .tiff
            || type.rawValue == "public.jpeg" || type.rawValue == "public.heic"
        if !isFile, let string = pboard.string(forType: .string) {
            let mended = LibraryTablePaste.repairingTables(string)
            if mended != string {
                let temporary = NSPasteboard.withUniqueName()
                defer { temporary.releaseGlobally() }
                temporary.setString(mended, forType: .string)
                return super.readSelection(from: temporary, type: .string)
            }
        }
        return super.readSelection(from: pboard, type: type)
    }

    /// What `writeSelection(to:types:)` writes with objects shown. AppKit's
    /// own list first reads every selected paragraph for right-to-left text,
    /// which takes long on a long selection.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        objectRenderer != nil ? [Self.objectPasteboardType, .string] : super.writablePasteboardTypes
    }

    /// What is copied reads as the sheets do: the line between two sheets
    /// becomes an empty line.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        if objectRenderer != nil { return copyTextObjects(to: pboard) }
        let text = string as NSString
        let selected = selectedRanges.map { text.substring(with: $0.rangeValue) }.joined(separator: "\n")
        guard selected.contains(MarkdownXL.sheetBreak) else { return super.writeSelection(to: pboard, types: types) }
        pboard.declareTypes([.string], owner: nil)
        return pboard.setString(selected.replacingOccurrences(of: MarkdownXL.sheetBreak + "\n", with: "\n"),
                                forType: .string)
    }

    // MARK: Drawing

    /// The page the column sits on, when 显示页面背景 is on.
    var pageRect: NSRect {
        let origin = textContainerOrigin
        let width = columnWidth + 2 * gutter
        let margin = (gutter * 0.6).rounded()
        let minX = max(bounds.minX, origin.x - margin)
        let maxX = min(bounds.maxX, origin.x + width + margin)
        return NSRect(x: minX, y: bounds.minY, width: max(0, maxX - minX), height: bounds.height)
    }

    /// 大纲 and 反向链接 bring a line into view; it lights up a moment, as
    /// Obsidian marks where it jumped to.
    func flashLine(at location: Int) {
        flash = (location, .now)
        flashTask?.cancel()
        flashTask = Task { @MainActor [weak self] in
            for _ in 0..<42 {
                try? await Task.sleep(for: .milliseconds(30))
                guard let self, !Task.isCancelled else { return }
                self.needsDisplay = true
            }
            self?.flash = nil
            self?.needsDisplay = true
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        let bandArea: NSRect
        if options.pageBackground {
            let page = pageRect
            pageColor.setFill()
            page.intersection(rect).fill()
            bandArea = page
        } else {
            bandArea = bounds
        }
        guard let manager = textLayoutManager, let storage = textStorage, storage.length > 0,
              let content = manager.textContentManager else { return }
        let origin = textContainerOrigin
        let local = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        var numbers: [Int: Int] = [:]
        if options.paragraphNumbers, let first = manager.textLayoutFragment(for: NSPoint(x: 0, y: max(0, local.minY))) {
            let end = manager.textLayoutFragment(for: NSPoint(x: 0, y: local.maxY))?.rangeInElement.endLocation
                ?? content.documentRange.endLocation
            let from = content.offset(from: content.documentRange.location, to: first.rangeInElement.location)
            let to = content.offset(from: content.documentRange.location, to: end)
            if from >= 0, to >= from { numbers = paragraphNumbers(in: NSRange(location: from, length: to - from)) }
        }
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: (bodyFontSize * 0.72).rounded(), weight: .regular)
        func band(_ frame: CGRect) -> NSRect {
            NSRect(x: bandArea.minX, y: frame.minY + origin.y, width: bandArea.width, height: frame.height)
        }
        if let first = manager.textLayoutFragment(for: NSPoint(x: 0, y: max(0, local.minY))) {
            manager.enumerateTextLayoutFragments(from: first.rangeInElement.location, options: [.ensuresLayout]) { fragment in
                let frame = fragment.layoutFragmentFrame
                if frame.minY > local.maxY { return false }
                let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
                guard offset >= 0, offset < storage.length else { return true }
                let attributes = storage.attributes(at: offset, effectiveRange: nil)
                if let color = attributes[.libraryLineBand] as? NSColor {
                    color.setFill()
                    band(frame).fill()
                }
                if attributes[.librarySheetBreak] != nil {
                    drawSheetBreak(in: frame, origin: origin)
                }
                if let number = numbers[offset], let line = fragment.textLineFragments.first {
                    let label = NSAttributedString(string: "\(number)", attributes: [
                        .font: numberFont, .foregroundColor: markColor,
                    ])
                    let baseline = frame.minY + origin.y + line.typographicBounds.minY + line.glyphOrigin.y
                    label.draw(at: NSPoint(x: origin.x - 10 - label.size().width, y: baseline - numberFont.ascender))
                }
                return true
            }
        }
        if options.focus == .line, let caret = caretLineRect() {
            lineFocusColor.setFill()
            NSRect(x: bandArea.minX, y: caret.minY, width: bandArea.width, height: caret.height).fill()
        }
        if let flash, let frame = paragraphRect(at: flash.location) {
            let elapsed = Date.now.timeIntervalSince(flash.start)
            let strength = max(0, 1 - elapsed / 1.2)
            NSColor.systemYellow.withAlphaComponent(0.4 * strength).setFill()
            NSRect(x: bandArea.minX, y: frame.minY, width: bandArea.width, height: frame.height).fill()
        }
    }

    /// A short dashed rule across the column, where one sheet ends and the next begins.
    private func drawSheetBreak(in frame: CGRect, origin: NSPoint) {
        let y = (frame.minY + origin.y + frame.height / 2).rounded() + 0.5
        let path = NSBezierPath()
        path.move(to: NSPoint(x: origin.x + gutter, y: y))
        path.line(to: NSPoint(x: origin.x + gutter + columnWidth, y: y))
        path.lineWidth = 1
        path.setLineDash([4, 4], count: 2, phase: 0)
        markColor.withAlphaComponent(0.6).setStroke()
        path.stroke()
    }

    /// The caret's line, in the view's coordinates.
    private func caretLineRect() -> NSRect? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              selectedRange().length == 0 else { return nil }
        let caret = selectedRange().location
        guard let location = content.location(content.documentRange.location, offsetBy: caret),
              let fragment = manager.textLayoutFragment(for: location) else { return nil }
        let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        let relative = caret - start
        let lines = fragment.textLineFragments
        guard let line = lines.first(where: { NSLocationInRange(relative, $0.characterRange) })
                ?? (relative > 0 ? lines.last : lines.first) else { return nil }
        let origin = textContainerOrigin
        let frame = fragment.layoutFragmentFrame
        return NSRect(x: 0, y: frame.minY + origin.y + line.typographicBounds.minY,
                      width: bounds.width, height: line.typographicBounds.height)
    }

    private func paragraphRect(at location: Int) -> NSRect? {
        guard let manager = textLayoutManager, let content = manager.textContentManager,
              let place = content.location(content.documentRange.location,
                                           offsetBy: min(max(0, location), textStorage?.length ?? 0)),
              let fragment = manager.textLayoutFragment(for: place) else { return nil }
        let frame = fragment.layoutFragmentFrame
        let height = fragment.textLineFragments.last.map { $0.typographicBounds.maxY } ?? frame.height
        return NSRect(x: 0, y: frame.minY + textContainerOrigin.y, width: bounds.width, height: height)
    }

    /// The number of each paragraph whose line starts in `range`, by where
    /// it starts, from 1 in each sheet; blank lines, comment blocks, fences,
    /// rules and table delimiter rows go uncounted. Counting resumes at the
    /// last checkpoint above.
    private func paragraphNumbers(in range: NSRange) -> [Int: Int] {
        guard let storage = textStorage, let map = currentBlockMap, map.count > 0 else { return [:] }
        let text: NSString = storage.mutableString
        let firstLine = map.line(at: range.location)
        let lastLine = map.line(at: min(NSMaxRange(range), storage.length))
        let resume = checkpoints.last(where: { $0.line <= firstLine }) ?? (line: 0, next: 1)
        var next = resume.next
        var numbers: [Int: Int] = [:]
        var line = resume.line
        while line <= lastLine {
            if line > resume.line, line % 256 == 0, line > (checkpoints.last?.line ?? 0) {
                checkpoints.append((line, next))
            }
            let block = map.blocks[line]
            let start = map.lines.starts[line]
            if map.lines.contentEnds[line] - start == 1, text.character(at: start) == 0x2063 {
                next = 1
            } else {
                switch block.kind {
                case .blank, .commentBlock, .codeFence, .divider: break
                case .tableRow where block.table?.role == .delimiter: break
                default:
                    if line >= firstLine { numbers[start] = next }
                    next += 1
                }
            }
            line += 1
        }
        return numbers
    }
}

/// Builds the editor's layout fragments: a line holding images gets one
/// that draws their previews in the room the line keeps below it; a divider
/// and a grid table's row get ones that draw their rule and lines, so these
/// move and change with the text. TextKit asks from its layout pass, so
/// what it reads is kept behind a lock.
nonisolated final class LibraryLayoutDelegate: NSObject, NSTextLayoutManagerDelegate {
    struct State {
        var previews: [String: CGImage] = [:]
        var height: CGFloat = 0
        var gap: CGFloat = 0
        var placeholder = CGColor(gray: 0.5, alpha: 0.12)
        /// A divider's rule; a grid table's lines and the band under its header.
        var rule = CGColor(gray: 0.5, alpha: 0.45)
        var tableLine = CGColor(gray: 0.5, alpha: 0.2)
        var tableHeader = CGColor(gray: 0.5, alpha: 0.05)
    }

    let state = Mutex(State())

    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                           in textElement: NSTextElement) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        guard let paragraph = textElement as? NSTextParagraph, paragraph.attributedString.length > 0
        else { return NSTextLayoutFragment(textElement: textElement, range: range) }
        let text = paragraph.attributedString
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        if let addresses = text.attribute(.libraryImage, at: 0, effectiveRange: nil) as? String {
            let fragment = LibraryImageLayoutFragment(textElement: textElement, range: range)
            state.withLock { state in
                fragment.images = addresses.split(separator: "\n").map { state.previews[String($0)] }
                fragment.previewHeight = state.height
                fragment.gap = state.gap
                fragment.placeholder = state.placeholder
            }
            fragment.leading = style?.headIndent ?? 0
            fragment.trailing = style?.tailIndent ?? 0
            return fragment
        }
        if let grid = text.attribute(.libraryTableGrid, at: 0, effectiveRange: nil) as? LibraryTableRowGrid {
            let fragment = LibraryTableRowLayoutFragment(textElement: textElement, range: range)
            fragment.edges = grid.edges
            fragment.isHeader = grid.isHeader
            fragment.isLast = grid.isLast
            state.withLock { state in
                fragment.lineColor = state.tableLine
                fragment.headerColor = state.tableHeader
            }
            return fragment
        }
        if text.attribute(.libraryDivider, at: 0, effectiveRange: nil) != nil {
            let fragment = LibraryDividerLayoutFragment(textElement: textElement, range: range)
            state.withLock { state in fragment.color = state.rule }
            fragment.leading = style?.headIndent ?? 0
            fragment.trailing = style?.tailIndent ?? 0
            return fragment
        }
        return NSTextLayoutFragment(textElement: textElement, range: range)
    }
}

/// A divider (---): the rule across the column through the middle of its
/// line. The marks hang left of the column.
nonisolated final class LibraryDividerLayoutFragment: NSTextLayoutFragment {
    var leading: CGFloat = 0
    /// The paragraph's tail indent: negative, from the right edge.
    var trailing: CGFloat = 0
    var color = CGColor(gray: 0.5, alpha: 0.45)

    /// The rule, in the fragment's own coordinates. The fragment is only as
    /// wide as the marks; the column is the container's.
    var rule: CGRect {
        let middle = textLineFragments.first.map { $0.typographicBounds.midY } ?? layoutFragmentFrame.height / 2
        let width = textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.maxX
        let right = trailing < 0 ? width + trailing : width
        return CGRect(x: leading - layoutFragmentFrame.minX, y: middle - 0.5, width: max(0, right - leading), height: 1)
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(rule)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        context.setFillColor(color)
        context.fill(context.onPixels(rule.offsetBy(dx: point.x, dy: point.y)))
        super.draw(at: point, in: context)
    }
}

/// A row of a grid table: its cells' lines, and under a header a band. Each
/// row draws its top line and its columns' edges, the last its bottom line
/// too, so the rows' boxes meet in one grid.
nonisolated final class LibraryTableRowLayoutFragment: NSTextLayoutFragment {
    /// Where each column starts, and the last one ends, from the container's left edge.
    var edges: [CGFloat] = []
    var isHeader = false
    var isLast = false
    var lineColor = CGColor(gray: 0.5, alpha: 0.2)
    var headerColor = CGColor(gray: 0.5, alpha: 0.05)

    /// The row's box, in the fragment's own coordinates.
    var box: CGRect {
        guard let first = edges.first, let last = edges.last, last > first else { return .null }
        return CGRect(x: first - layoutFragmentFrame.minX, y: 0, width: last - first,
                      height: layoutFragmentFrame.height)
    }

    override var renderingSurfaceBounds: CGRect {
        let box = box
        return box.isNull ? super.renderingSurfaceBounds : super.renderingSurfaceBounds.union(box)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        let box = box
        if !box.isNull, let first = edges.first {
            let row = box.offsetBy(dx: point.x, dy: point.y)
            if isHeader {
                context.setFillColor(headerColor)
                context.fill(row)
            }
            var lines = [CGRect(x: row.minX, y: row.minY, width: row.width, height: 1)]
            if isLast { lines.append(CGRect(x: row.minX, y: row.maxY - 1, width: row.width, height: 1)) }
            for edge in edges {
                lines.append(CGRect(x: min(row.minX + edge - first, row.maxX - 1), y: row.minY, width: 1, height: row.height))
            }
            // One path: where lines cross they are not drawn twice as dark.
            context.addRects(lines.map { context.onPixels($0) })
            context.setFillColor(lineColor)
            context.fillPath()
        }
        super.draw(at: point, in: context)
    }
}

private nonisolated extension CGContext {
    /// `rect` with its edges on whole pixels, so a thin line stays sharp.
    func onPixels(_ rect: CGRect) -> CGRect {
        let device = convertToDeviceSpace(rect)
        let minX = device.minX.rounded(), minY = device.minY.rounded()
        let maxX = max(minX + 1, device.maxX.rounded()), maxY = max(minY + 1, device.maxY.rounded())
        return convertToUserSpace(CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }
}

/// A line with images, and their previews under it, side by side at the
/// height the author chose (图片预览), rounded at the corners.
nonisolated final class LibraryImageLayoutFragment: NSTextLayoutFragment {
    var images: [CGImage?] = []
    var previewHeight: CGFloat = 0
    var gap: CGFloat = 0
    var leading: CGFloat = 0
    /// The paragraph's tail indent: negative, from the right edge.
    var trailing: CGFloat = 0
    var placeholder = CGColor(gray: 0.5, alpha: 0.12)

    /// Where the previews go, in the fragment's own coordinates.
    var previewArea: CGRect {
        let top = (textLineFragments.last?.typographicBounds.maxY ?? 0) + gap
        let right = trailing < 0 ? layoutFragmentFrame.width + trailing : layoutFragmentFrame.width
        return CGRect(x: leading, y: top, width: max(0, right - leading), height: previewHeight)
    }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(previewArea)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        let area = previewArea.offsetBy(dx: point.x, dy: point.y)
        guard area.width > 8, area.height > 8 else { return }
        var x = area.minX
        for image in images {
            let natural: CGSize
            if let image, image.height > 0 {
                natural = CGSize(width: area.height * CGFloat(image.width) / CGFloat(image.height), height: area.height)
            } else {
                natural = CGSize(width: area.height * 1.4, height: area.height)
            }
            let room = area.maxX - x
            guard room > 16 else { break }
            let scale = min(1, room / natural.width)
            let rect = CGRect(x: x, y: area.minY, width: (natural.width * scale).rounded(),
                              height: (natural.height * scale).rounded())
            context.saveGState()
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
            context.clip()
            if let image {
                // The text is drawn flipped; the picture is turned the right way up.
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: 1, y: -1)
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            } else {
                context.setFillColor(placeholder)
                context.fill(rect)
            }
            context.restoreGState()
            x = rect.maxX + gap
        }
    }
}

/// Previews made small once, and grey unless 全色 is on.
nonisolated enum LibraryImagePreview {
    static func make(from data: Data, height: CGFloat, scale: CGFloat, fullColor: Bool) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let pixels = max(32, Int((height * scale * 3).rounded()))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return fullColor ? image : grey(image)
    }

    /// The picture in shades of grey, its transparency kept.
    static func grey(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return image }
        let row = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: row * height)
        for y in 0..<height {
            for x in 0..<width {
                let index = y * row + x * 4
                let luma = 0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1])
                    + 0.0722 * Double(pixels[index + 2])
                let value = UInt8(min(255, luma.rounded()))
                pixels[index] = value
                pixels[index + 1] = value
                pixels[index + 2] = value
            }
        }
        return context.makeImage() ?? image
    }
}

/// One editor: one sheet, or several written one after another (接合 and a
/// choice of several in the list), a rule between each. The text view owns
/// the text while it is open: it publishes each sheet to the model after a
/// pause and when it closes, and takes over what another editor on the same
/// sheet wrote.
struct LibraryTextEditor: NSViewRepresentable {
    struct Segment: Equatable {
        let sheetID: UUID
        let text: String
        /// The counts the 文库 keeps for the sheet: opening a long sheet
        /// does not count it again.
        var statistics: TextStatistics? = nil

        static func == (lhs: Self, rhs: Self) -> Bool {
            // SwiftUI compares segments while updating the representable. Check
            // small values first and compare source UTF-16 without Swift's
            // scalar-by-scalar foreign-string normalization path.
            lhs.sheetID == rhs.sheetID && lhs.statistics == rhs.statistics
                && (lhs.text as NSString).isEqual(to: rhs.text)
        }
    }

    /// Between two sheets: an empty line holding only an invisible separator.
    static let separator = "\n" + MarkdownXL.sheetBreak + "\n"

    let segments: [Segment]
    let style: LibraryTextStyle
    var options = LibraryEditorOptions()
    let isEditable: Bool
    /// The latest text each sheet was given by any editor.
    var externalChanges: [UUID: LibraryEditorSync.Change] = [:]
    let session: LibraryEditorSession
    let sync: LibraryEditorSync
    var attachments = LibraryAttachmentSource.none
    let linkTitles: (String) -> [String]
    let onPublish: (UUID, String, TextStatistics) -> Void
    let onFocus: () -> Void
    let onOpenLink: (LibraryLinkTarget) -> Void
    /// Counts of a long sheet, arriving after its text; never writes text.
    var onCount: (UUID, String, TextStatistics) -> Void = { _, _, _ in }

    /// A sheet's own text never holds the separator.
    static func cleaned(_ text: String) -> String {
        // Its bytes are searched for in place: a search by Character reads a
        // long sheet's every grapheme cluster (about 60 ms for 1.5 million characters).
        let holdsBreak = text.utf8.withContiguousStorageIfAvailable { bytes in
            memmem(bytes.baseAddress, bytes.count, sheetBreakUTF8, sheetBreakUTF8.count) != nil
        } ?? ((text as NSString).range(of: MarkdownXL.sheetBreak, options: .literal).location != NSNotFound)
        return holdsBreak ? text.replacingOccurrences(of: MarkdownXL.sheetBreak, with: "") : text
    }

    private static let sheetBreakUTF8 = Array(MarkdownXL.sheetBreak.utf8)

    /// Copy TextKit's UTF-16 in bulk. Bridging NSBigMutableString and then
    /// calling makeContiguousUTF8 walks one scalar at a time (about 80 ms for
    /// 1.5 million characters); the buffer decoder produces native Swift
    /// storage in a few milliseconds and keeps source offsets unchanged.
    static func snapshot(_ text: NSString, range: NSRange) -> String {
        let units = [UInt16](unsafeUninitializedCapacity: range.length) { buffer, count in
            if let address = buffer.baseAddress { text.getCharacters(address, range: range) }
            count = range.length
        }
        return String(decoding: units, as: UTF16.self)
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        makeEditorView(coordinator: context.coordinator)
    }

    func makeEditorView(coordinator: Coordinator) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.backgroundColor = style.palette.background
        // NSTextView setters can deactivate even another view's input context.
        // Return only the host during SwiftUI's transaction; create the entire
        // text input client afterwards, not just its delegate/session binding.
        coordinator.prepare(scrollView)
        return scrollView
    }

    private func makeTextView() -> LibraryTextView {
        let textView = LibraryTextView.make(
            text: segments.map { Self.cleaned($0.text) }.joined(separator: Self.separator))
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.drawsBackground = true
        textView.insertionPointColor = .controlAccentColor
        textView.setAccessibilityLabel(segments.count > 1 ? "接合的文稿正文" : "文稿正文")
        return textView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        updateEditorView(coordinator: context.coordinator)
    }

    func updateEditorView(coordinator: Coordinator) {
        coordinator.parent = self
        coordinator.scheduleUpdate()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LibraryTextEditor
        let id = UUID()
        let sheetIDs: [UUID]
        weak var textView: LibraryTextView?
        private(set) var style: LibraryTextStyle
        private(set) var options = LibraryEditorOptions()
        private var styler: LibraryTextStyler
        private let undoManager = UndoManager()
        private let layoutDelegate = LibraryLayoutDelegate()
        private var dirty: NSRange?
        private var isStyling = false
        private var publishTask: Task<Void, Never>?
        private var publishDeadlineTask: Task<Void, Never>?
        var maximumPublishDelay: Duration = .seconds(5)
        private var selectionTask: Task<Void, Never>?
        private var lastPublished: [UUID: String] = [:]
        private var counts: [UUID: TextStatistics] = [:]
        /// Each sheet's line counts, so a long sheet recounts only what changed.
        private var memos: [UUID: TextStatisticsMemo] = [:]
        private let selectionMemo = TextStatisticsMemo()
        /// Long sheets are counted in the background; a newer count wins.
        private var countTasks: [UUID: Task<Void, Never>] = [:]
        private var countGenerations: [UUID: Int] = [:]
        private var selectionCountTask: Task<Void, Never>?
        /// What a long text still needs styled, and the task styling it.
        private var unstyled = IndexSet()
        private var styleTask: Task<Void, Never>?
        private var appliedSerials: [UUID: Int] = [:]
        private var cachedRanges: [NSRange]?
        /// Image addresses already looked up, found or not.
        private var lookedUpImages: Set<String> = []
        /// 固定滚动 › 可变: where the line sat when typing began.
        private var variableAnchor: CGFloat?
        private var isEditingText = false
        private var isScrollingItself = false
        /// The sentence or paragraph 突出显示 keeps clear.
        private var focusRange: NSRange?
        private var scrollObserver: NSObjectProtocol?
        private weak var pendingScrollView: NSScrollView?
        private var updateTask: Task<Void, Never>?
        private var updateGeneration = 0
        private var isClosed = false
        private var isAITransaction = false
        private var adoptingSheetID: UUID?
        private var archivedConflictHashes: [UUID: String] = [:]
        /// Counts edits to the characters; publishing reads the text only
        /// when it moved on from the last publication.
        private var textRevision = 0
        private var publishedRevision = 0

        func prepare(_ scrollView: NSScrollView) {
            pendingScrollView = scrollView
            scheduleUpdate()
        }

        /// TextKit can run the input method's nested event loop even for an
        /// offscreen editor. Both TextKit updates and observable session writes
        /// must happen after SwiftUI's make/update transaction has returned.
        func scheduleUpdate() {
            guard !isClosed else { return }
            updateGeneration &+= 1
            guard updateTask == nil else { return }
            updateTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, !self.isClosed else { return }
                let generation = self.updateGeneration
                if let scrollView = self.pendingScrollView {
                    self.pendingScrollView = nil
                    let textView = self.parent.makeTextView()
                    // IME work can pump a nested run loop, during which SwiftUI
                    // may remove this host. Never install a cancelled editor.
                    guard !Task.isCancelled, !self.isClosed else { return }
                    scrollView.documentView = textView
                    self.attach(textView)
                }
                if let textView = self.textView {
                    if textView.isEditable != self.parent.isEditable {
                        textView.isEditable = self.parent.isEditable
                    }
                    if self.style != self.parent.style { self.apply(self.parent.style) }
                    if self.options != self.parent.options { self.apply(self.parent.options) }
                    for (sheetID, change) in self.parent.externalChanges where change.origin != self.id {
                        if change.serial > self.appliedSerial(of: sheetID) { self.adopt(change, sheet: sheetID) }
                    }
                    // A sibling may publish between makeNSView and attachment.
                    self.adoptPending()
                }
                self.updateTask = nil
                if generation != self.updateGeneration { self.scheduleUpdate() }
            }
        }

        init(_ parent: LibraryTextEditor) {
            self.parent = parent
            sheetIDs = parent.segments.map(\.sheetID)
            style = parent.style
            styler = LibraryTextStyler(style: parent.style)
            super.init()
            for segment in parent.segments {
                let text = LibraryTextEditor.cleaned(segment.text)
                lastPublished[segment.sheetID] = text
                counts[segment.sheetID] = segment.statistics ?? memo(for: segment.sheetID).statistics(of: text)
                appliedSerials[segment.sheetID] = parent.externalChanges[segment.sheetID]?.serial ?? 0
            }
        }

        func appliedSerial(of sheetID: UUID) -> Int { appliedSerials[sheetID] ?? 0 }

        func attach(_ textView: LibraryTextView) {
            guard !isClosed else { return }
            self.textView = textView
            textView.delegate = self
            // Dividers and grid rows lay out in fragments that draw their lines.
            textView.textLayoutManager?.delegate = layoutDelegate
            let renderer = LibraryObjectRenderer(style: style)
            renderer.textView = textView
            renderer.imageData = parent.attachments.imageData
            renderer.imagesInFullColor = parent.options.imagesInFullColor
            textView.objectRenderer = renderer
            (textView.textLayoutManager?.textContentManager as? NSTextContentStorage)?.delegate = renderer
            textView.linkTitles = { [weak self] partial in self?.parent.linkTitles(partial) ?? [] }
            textView.onCommandClick = { [weak self] index in self?.openLink(at: index) ?? false }
            textView.onEditObject = { [weak self] object in self?.parent.session.editObject(object) }
            textView.onObjectInput = { [weak self] inserted in self?.parent.session.recognizeObjectInput(inserted) }
            textView.onFocus = { [weak self] in
                self?.adoptPending()
                self?.parent.onFocus()
            }
            textView.onTableWidthChange = { [weak self] in self?.restyleTables() }
            textView.onImport = { [weak self] pasteboard, range in self?.importItems(from: pasteboard, at: range) }
            textView.onCharactersEdited = { [weak self] range, delta in self?.charactersEdited(range, changeInLength: delta) }
            textView.updateDragTypeRegistration()
            let session = parent.session
            session.textView = textView
            session.scrollView = textView.enclosingScrollView
            session.publishHandler = { [weak self] force in self?.publishNow(force: force) }
            session.sheetStart = { [weak self] sheetID in self?.start(of: sheetID) }
            session.sheetLocator = { [weak self] location in self?.sheet(at: location) }
            session.adoptHandler = { [weak self] in self?.adoptPending() }
            session.aiCaptureHandler = { [weak self] in
                guard let self else { throw WorkbenchError.message("原来的编辑器已关闭。") }
                return try self.captureAIContext()
            }
            session.aiCommitHandler = { [weak self] transaction in
                guard let self else { throw WorkbenchError.message("原来的编辑器已关闭。") }
                return try self.applyAIReplacement(transaction)
            }
            session.historyCommitHandler = { [weak self] transaction in
                guard let self else { throw WorkbenchError.message("原来的编辑器已关闭。") }
                return try self.applyAIReplacement(LibraryAIEditorCommit(snapshot: transaction.snapshot,
                    range: transaction.range, replacement: transaction.replacement, persist: transaction.persist),
                    preservingObjects: false, actionName: "恢复正文版本")
            }
            LibraryEditorSync.register(session)
            if let clip = textView.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                scrollObserver = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.didScroll() }
                }
            }
            apply(style, force: true)
            apply(parent.options)
            reportCounts()
            updateSelectionState()
            let wantsFocus = session.wantsFocus
            session.wantsFocus = false
            let reveal = session.pendingReveal
            session.pendingReveal = nil
            if wantsFocus || reveal != nil {
                // Once the view is in its window and laid out.
                Task { @MainActor [weak self, weak textView] in
                    guard let self, !self.isClosed, let textView,
                          self.parent.session.textView === textView else { return }
                    if let reveal {
                        self.parent.session.reveal(reveal.location, in: reveal.sheetID, flashes: true)
                    } else {
                        textView.window?.makeFirstResponder(textView)
                    }
                }
            }
        }

        /// Writes what is unpublished and lets go of the view.
        func close() {
            guard !isClosed else { return }
            isClosed = true
            updateTask?.cancel()
            updateTask = nil
            pendingScrollView = nil
            guard textView != nil else { return }
            // A sibling's newer publication must win over a pending update.
            adoptPending()
            if let textView, textView.hasMarkedText() { textView.unmarkText() }
            publishNow(force: true)
            publishDeadlineTask?.cancel()
            publishDeadlineTask = nil
            selectionTask?.cancel()
            selectionCountTask?.cancel()
            styleTask?.cancel()
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            scrollObserver = nil
            let session = parent.session
            if session.textView === textView {
                LibraryEditorSync.unregister(session)
                session.objectRequest = nil
                session.textView = nil
                session.scrollView = nil
                session.publishHandler = nil
                session.sheetStart = nil
                session.sheetLocator = nil
                session.adoptHandler = nil
                session.aiCaptureHandler = nil
                session.aiCommitHandler = nil
                session.historyCommitHandler = nil
            }
            textView?.textLayoutManager?.renderingAttributesValidator = nil
            textView?.textLayoutManager?.delegate = nil
            textView?.delegate = nil
        }

        // MARK: Sheets in the text

        /// Each sheet's range in `text`, in order. One sheet: the whole text.
        private func segmentRanges(in text: NSString) -> [NSRange] {
            guard sheetIDs.count > 1 else { return [NSRange(location: 0, length: text.length)] }
            let separator = LibraryTextEditor.separator as NSString
            var ranges: [NSRange] = []
            var start = 0
            while start <= text.length {
                let found = text.range(of: separator as String, options: .literal,
                                       range: NSRange(location: start, length: text.length - start))
                guard found.location != NSNotFound else {
                    ranges.append(NSRange(location: start, length: text.length - start))
                    break
                }
                ranges.append(NSRange(location: start, length: found.location - start))
                start = found.location + separator.length
            }
            return ranges
        }

        private var ranges: [NSRange] {
            if let cachedRanges { return cachedRanges }
            let computed = segmentRanges(in: textView?.textStorage?.mutableString ?? "")
            cachedRanges = computed
            return computed
        }

        /// Where a sheet starts in the editor's text.
        func start(of sheetID: UUID) -> Int? {
            guard let index = sheetIDs.firstIndex(of: sheetID), index < ranges.count else { return nil }
            return ranges[index].location
        }

        /// The sheet holding `location`, and where that sheet starts.
        private func sheet(at location: Int) -> (id: UUID, start: Int)? {
            let ranges = ranges
            guard ranges.count == sheetIDs.count else { return sheetIDs.first.map { ($0, 0) } }
            for (index, range) in ranges.enumerated() where location <= NSMaxRange(range) {
                return (sheetIDs[index], range.location)
            }
            return sheetIDs.last.map { ($0, ranges.last?.location ?? 0) }
        }

        /// The separators' ranges: three characters each, never edited.
        private var separatorRanges: [NSRange] {
            let ranges = ranges
            guard ranges.count > 1 else { return [] }
            return ranges.dropLast().map { NSRange(location: NSMaxRange($0), length: 3) }
        }

        /// An edit there would join two sheets or split one: refused.
        private func touchesSeparator(_ range: NSRange) -> Bool {
            for separator in separatorRanges {
                if range.length == 0 {
                    if range.location > separator.location, range.location < NSMaxRange(separator) { return true }
                } else if NSIntersectionRange(range, separator).length > 0 {
                    return true
                }
            }
            return false
        }

        // MARK: Style

        func apply(_ style: LibraryTextStyle, force: Bool = false) {
            guard force || style != self.style, let textView, let storage = textView.textStorage else { return }
            let previewsChange = force || style.imagePreviewHeight != self.style.imagePreviewHeight
                || style.isDark != self.style.isDark
            self.style = style
            textView.objectRenderer?.style = style
            textView.objectRenderer?.invalidate()
            styler = LibraryTextStyler(style: style)
            let palette = style.palette
            textView.insertionPointColor = style.caretUsesTextColor ? palette.text : .controlAccentColor
            textView.gutter = style.gutter
            textView.columnWidth = style.columnWidth
            textView.typingAttributes = styler.typingAttributes
            textView.appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)
            textView.markColor = palette.secondaryText
            textView.bodyFontSize = style.fontSize
            textView.lineFocusColor = palette.text.withAlphaComponent(palette.isDark ? 0.08 : 0.05)
            paintBackground()
            layoutDelegate.state.withLock { state in
                state.height = style.imagePreviewHeight
                state.gap = style.imageGap
                state.placeholder = palette.text.withAlphaComponent(0.08).cgColor
                state.rule = palette.secondaryText.withAlphaComponent(0.45).cgColor
                state.tableLine = palette.text.withAlphaComponent(palette.isDark ? 0.24 : 0.18).cgColor
                state.tableHeader = palette.text.withAlphaComponent(palette.isDark ? 0.07 : 0.045).cgColor
                if previewsChange { state.previews = [:] }
            }
            if previewsChange { lookedUpImages = [] }
            restyleAll(storage)
            updateFocusRange()
            textView.needsDisplay = true
        }

        func apply(_ options: LibraryEditorOptions) {
            let old = self.options
            self.options = options
            textView?.options = options
            if old.pageBackground != options.pageBackground { paintBackground() }
            if old.imagesInFullColor != options.imagesInFullColor {
                textView?.objectRenderer?.imagesInFullColor = options.imagesInFullColor
                textView?.objectRenderer?.invalidate()
                if let storage = textView?.textStorage { restyleAll(storage) }
            }
            if old.focus != options.focus { installFocus() }
            if old.scrolling != options.scrolling { setScrolling() }
        }

        /// The page and the room around it.
        private func paintBackground() {
            guard let textView else { return }
            let palette = style.palette
            let surround = palette.isDark
                ? palette.background.blended(withFraction: 0.3, of: .black) ?? palette.background
                : palette.background.blended(withFraction: 0.05, of: palette.text) ?? palette.background
            let background = options.pageBackground ? surround : palette.background
            textView.backgroundColor = background
            textView.pageColor = palette.background
            textView.enclosingScrollView?.backgroundColor = background
        }

        private func restyleDirty() {
            guard let textView, let storage = textView.textStorage else { return }
            // Besides the edited lines, those the edit made read differently:
            // below a fence opened or closed, a line that joined a table.
            let changed = textView.takeChangedBlocks()
            defer { dirty = nil }
            guard let edited = dirty ?? changed else { return }
            let length = storage.length
            func clamped(_ range: NSRange) -> NSRange {
                let start = min(max(0, range.location), length)
                return NSRange(location: start, length: min(max(0, range.length), length - start))
            }
            let all = wholeTables(clamped(changed.map { NSUnionRange($0, edited) } ?? edited))
            if all.length > Self.stylePiece * 2 {
                // A long paste, a fence opened above a long stretch: the edit
                // now, the rest piece by piece, what is on screen first.
                if edited.length <= Self.stylePiece * 2 { style(clamped(edited)) }
                styleLater(all)
            } else {
                style(all)
            }
            if length == 0 { textView.typingAttributes = styler.typingAttributes }
        }

        /// An edit in a table changes its columns: all its rows are set again.
        private func wholeTables(_ range: NSRange) -> NSRange {
            guard let textView, range.length <= Self.stylePiece else { return range }
            let blocks = textView.blocks(in: range, wholeTables: true)
            guard let first = blocks.first(where: { $0.table != nil }),
                  let last = blocks.last(where: { $0.table != nil }) else { return range }
            return NSUnionRange(range, NSRange(location: first.range.location,
                                               length: NSMaxRange(last.range) - first.range.location))
        }

        /// The room for tables changed: every table is set again, those on
        /// screen first.
        private func restyleTables() {
            guard let textView, let storage = textView.textStorage, storage.length > 0 else { return }
            let seen = visibleCharacters()
            let near = NSRange(location: max(0, seen.location - 2_000), length: seen.length + 4_000)
            for range in textView.tableRanges() where NSMaxRange(range) <= storage.length {
                if range.length <= Self.stylePiece, NSIntersectionRange(range, near).length > 0 {
                    style(range)
                } else {
                    styleLater(range)
                }
            }
        }

        // MARK: Styling a long text

        /// Up to twice this many characters are styled at once; more are
        /// styled bit by bit.
        static let stylePiece = 40_000
        /// Characters styled in one step of that: few enough that a key
        /// pressed meanwhile waits only a few milliseconds.
        static let styleStep = 8_000

        /// Styles the whole text: at once when short; a long one first takes
        /// the body's look everywhere (so lines keep about their height), then
        /// its headings and marks piece by piece, what is on screen first.
        private func restyleAll(_ storage: NSTextStorage) {
            styleTask?.cancel()
            styleTask = nil
            unstyled = []
            let whole = NSRange(location: 0, length: storage.length)
            guard whole.length > Self.stylePiece * 2 else {
                style(whole)
                return
            }
            isStyling = true
            storage.setAttributes(styler.typingAttributes, range: whole)
            isStyling = false
            styleLater(whole)
        }

        /// Styles the lines `range` touches, now.
        @discardableResult
        private func style(_ range: NSRange) -> NSRange {
            guard let textView, let storage = textView.textStorage else { return range }
            isStyling = true
            let styled = styler.restyle(storage, around: range, blocks: { textView.blocks(in: $0) })
            isStyling = false
            unstyled.remove(integersIn: styled.location..<NSMaxRange(styled))
            loadImages(in: styled)
            // What the background draws beside the lines (a theme's bands,
            // the rules between sheets, paragraph numbers) follows lines set
            // again or moved by an edit. Dividers and tables draw with their lines.
            if styler.hasBands || sheetIDs.count > 1 || options.paragraphNumbers { textView.needsDisplay = true }
            return styled
        }

        private func styleLater(_ range: NSRange) {
            guard range.length > 0 else { return }
            unstyled.insert(integersIn: range.location..<NSMaxRange(range))
            styleNextPiece()
            guard styleTask == nil else { return }
            styleTask = Task { [weak self] in
                while !Task.isCancelled, let self, !self.unstyled.isEmpty {
                    // Typing and scrolling go first.
                    try? await Task.sleep(for: .milliseconds(2))
                    guard !Task.isCancelled else { return }
                    self.styleNextPiece()
                }
                if !Task.isCancelled { self?.styleTask = nil }
            }
        }

        private func styleNextPiece() {
            guard let textView, let storage = textView.textStorage, var start = unstyled.first else { return }
            let length = storage.length
            guard start < length else {
                unstyled = []
                return
            }
            let seen = visibleCharacters()
            let lower = min(max(0, seen.location - 2_000), length)
            let upper = max(lower, min(length, NSMaxRange(seen) + 2_000))
            if let onScreen = unstyled.integerGreaterThanOrEqualTo(lower), onScreen < upper { start = onScreen }
            style(NSRange(location: start, length: min(Self.styleStep, length - start)))
        }

        /// The characters on screen; before the view is in a window, the caret.
        private func visibleCharacters() -> NSRange {
            guard let textView else { return NSRange(location: 0, length: 0) }
            let rect = textView.visibleRect
            guard textView.window != nil, rect.height > 0 else {
                return NSRange(location: textView.selectedRange().location, length: 0)
            }
            let top = textView.characterIndexForInsertion(at: NSPoint(x: rect.midX, y: rect.minY))
            let bottom = textView.characterIndexForInsertion(at: NSPoint(x: rect.midX, y: rect.maxY))
            return NSRange(location: min(top, bottom), length: abs(bottom - top))
        }

        /// What is still to be styled moves with the text.
        private func charactersEdited(_ range: NSRange, changeInLength delta: Int) {
            textRevision &+= 1
            guard !unstyled.isEmpty else { return }
            // What was replaced ended here, before the edit.
            unstyled.shift(startingAt: NSMaxRange(range) - delta, by: delta)
            unstyled.remove(integersIn: range.location..<NSMaxRange(range))
        }

        // MARK: Images

        /// Looks up the images the lines in `range` show, once each.
        private func loadImages(in range: NSRange) {
            guard style.imagePreviewLines > 0, let textView, let storage = textView.textStorage,
                  range.length > 0, NSMaxRange(range) <= storage.length else { return }
            var wanted: [String] = []
            storage.enumerateAttribute(.libraryImage, in: range) { value, _, _ in
                guard let addresses = value as? String else { return }
                for address in addresses.split(separator: "\n").map(String.init)
                where !lookedUpImages.contains(address) && !wanted.contains(address) {
                    wanted.append(address)
                }
            }
            guard !wanted.isEmpty else { return }
            let scale = textView.window?.backingScaleFactor ?? 2
            let height = style.imagePreviewHeight
            let fullColor = options.imagesInFullColor
            var found: [String: CGImage] = [:]
            for address in wanted {
                lookedUpImages.insert(address)
                if let data = parent.attachments.imageData(address),
                   let preview = LibraryImagePreview.make(from: data, height: height, scale: scale, fullColor: fullColor) {
                    found[address] = preview
                }
            }
            guard !found.isEmpty else { return }
            layoutDelegate.state.withLock { $0.previews.merge(found) { $1 } }
            relayoutImageLines()
        }

        /// Lines with images get new fragments, so the previews show.
        private func relayoutImageLines() {
            guard let textView, let manager = textView.textLayoutManager,
                  let content = manager.textContentManager, let storage = textView.textStorage else { return }
            storage.enumerateAttribute(.libraryImage, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard value != nil,
                      let start = content.location(content.documentRange.location, offsetBy: range.location),
                      let end = content.location(start, offsetBy: range.length),
                      let textRange = NSTextRange(location: start, end: end) else { return }
                manager.invalidateLayout(for: textRange)
            }
            textView.needsDisplay = true
        }

        private func importItems(from pasteboard: NSPasteboard, at range: NSRange) -> String? {
            if let string = pasteboard.string(forType: .string), string.hasPrefix(LibrarySheetDrag.prefix) {
                let links = LibrarySheetDrag.ids(in: [string]).compactMap(parent.attachments.linkToSheet)
                return links.isEmpty ? nil : links.joined(separator: " ")
            }
            guard let sheet = sheet(at: range.location) else { return nil }
            return parent.attachments.importItems(pasteboard, sheet.id)
        }

        // MARK: AI edits through the live Markdown storage

        func captureAIContext() throws -> LibraryAIEditorSnapshot {
            guard !isClosed, !isAITransaction, let textView,
                  parent.session.textView === textView, textView.isEditable,
                  !textView.hasMarkedText() else {
                throw WorkbenchError.message("请先完成中文组字，并打开可编辑的文稿再试。")
            }
            adoptPending()
            publishNow(force: true)
            guard !textView.hasMarkedText(), textView.selectedRanges.count == 1,
                  let storage = textView.textStorage else {
                throw WorkbenchError.message("请先完成输入，并只选择一段连续正文。")
            }
            let selection = textView.selectedRange()
            let ranges = segmentRanges(in: storage.mutableString)
            guard ranges.count == sheetIDs.count,
                  let index = ranges.firstIndex(where: {
                      selection.location >= $0.location && selection.location <= NSMaxRange($0)
                          && selection.length <= NSMaxRange($0) - selection.location
                  }) else {
                throw WorkbenchError.message("这次选择跨过了接合文稿的分隔，请在同一篇文稿里选取正文。")
            }
            let range = ranges[index]
            let text = LibraryTextEditor.snapshot(storage.mutableString, range: range)
            let local = CreativeTextRange(NSRange(location: selection.location - range.location, length: selection.length))
            try LibraryAIObjectPolicy.validateRange(local.nsRange, in: text as NSString)
            return LibraryAIEditorSnapshot(sheetID: sheetIDs[index], text: text, selection: local)
        }

        func applyAIReplacement(_ transaction: LibraryAIEditorCommit, preservingObjects: Bool = true,
                                actionName: String = "留下小说试稿") throws -> String {
            let current = try captureAIContext()
            let snapshot = transaction.snapshot
            guard current.sheetID == snapshot.sheetID,
                  current.contentHash == snapshot.contentHash,
                  current.text.utf16.elementsEqual(snapshot.text.utf16) else {
                throw WorkbenchError.message("这篇文稿已修改或已切换，请按当前正文重新试写；旧试稿仍保留。")
            }
            if preservingObjects {
                try LibraryAIObjectPolicy.validate(text: current.text, range: transaction.range,
                                                   replacement: transaction.replacement)
            } else {
                try LibraryAIObjectPolicy.validateRange(transaction.range.nsRange, in: current.text as NSString)
                guard !transaction.replacement.contains(MarkdownXL.sheetBreak) else {
                    throw WorkbenchError.message("历史文字包含文稿分隔符，不能覆盖当前文稿。")
                }
            }
            guard let textView, let storage = textView.textStorage,
                  let start = start(of: snapshot.sheetID) else {
                throw WorkbenchError.message("原来的文稿位置已变化，正文没有改动。")
            }
            let range = NSRange(location: start + transaction.range.location, length: transaction.range.length)
            let selected = (snapshot.text as NSString).substring(with: transaction.range.nsRange)
            let after = (snapshot.text as NSString).replacingCharacters(in: transaction.range.nsRange,
                                                                       with: transaction.replacement)
            guard !after.utf16.elementsEqual(current.text.utf16) else {
                throw WorkbenchError.message("试稿与当前正文相同，无需采用。")
            }
            let originalSelection = textView.selectedRange()
            let originalScroll = textView.enclosingScrollView?.contentView.bounds.origin
            let previousSerial = parent.sync.latest(for: snapshot.sheetID)?.serial
            publishTask?.cancel()
            publishTask = nil
            textView.breakUndoCoalescing()
            isAITransaction = true
            textView.isReplacingObject = true
            undoManager.disableUndoRegistration()
            var didReplace = false
            do {
                guard textView.shouldChangeText(in: range, replacementString: transaction.replacement) else {
                    throw WorkbenchError.message("编辑器没有接受这次替换，正文没有改动。")
                }
                storage.replaceCharacters(in: range, with: transaction.replacement)
                didReplace = true
                textView.didChangeText()
                let inserted = NSRange(location: range.location, length: transaction.replacement.utf16.count)
                textView.setSelectedRange(NSRange(location: NSMaxRange(inserted), length: 0))
                guard !isClosed, self.textView === textView, parent.session.textView === textView,
                      parent.sync.latest(for: snapshot.sheetID)?.serial == previousSerial,
                      let index = sheetIDs.firstIndex(of: snapshot.sheetID) else {
                    throw WorkbenchError.message("采用时文稿或另一窗格发生变化，已恢复采用前的正文。")
                }
                let actualRanges = segmentRanges(in: storage.mutableString)
                guard actualRanges.count == sheetIDs.count,
                      LibraryTextEditor.snapshot(storage.mutableString, range: actualRanges[index]).utf16.elementsEqual(after.utf16) else {
                    throw WorkbenchError.message("编辑器没有保留完整的替换内容，已恢复正文。")
                }
                // This is the only fallible persistence point. No other pane
                // has received the temporary text yet.
                try transaction.persist(snapshot.sheetID, after)
                undoManager.enableUndoRegistration()
                textView.isReplacingObject = false
                isAITransaction = false
                textView.breakUndoCoalescing()
                undoManager.beginUndoGrouping()
                undoManager.registerUndo(withTarget: self) { target in
                    target.undoAIReplacement(sheetID: snapshot.sheetID,
                        range: NSRange(location: transaction.range.location, length: transaction.replacement.utf16.count),
                        replacing: after, with: selected, selection: originalSelection, actionName: actionName)
                }
                undoManager.setActionName(actionName)
                undoManager.endUndoGrouping()
                publishNow(force: true)
                textView.scrollRangeToVisible(textView.selectedRange())
                return after
            } catch {
                if didReplace {
                    let replaced = NSRange(location: range.location, length: transaction.replacement.utf16.count)
                    storage.replaceCharacters(in: replaced, with: selected)
                    textView.didChangeText()
                    textView.setSelectedRange(originalSelection)
                    if let originalScroll, let scroll = textView.enclosingScrollView {
                        scroll.contentView.scroll(to: originalScroll)
                        scroll.reflectScrolledClipView(scroll.contentView)
                    }
                }
                undoManager.enableUndoRegistration()
                textView.isReplacingObject = false
                isAITransaction = false
                textView.breakUndoCoalescing()
                // A concurrent peer publication stays authoritative. On an
                // ordinary save failure this is a no-op and the typed text stays.
                adoptPending()
                throw error
            }
        }

        private func undoAIReplacement(sheetID: UUID, range: NSRange, replacing expected: String,
                                        with original: String, selection: NSRange, actionName: String = "留下小说试稿") {
            guard !isClosed, !isAITransaction, let textView, let storage = textView.textStorage,
                  !textView.hasMarkedText(), let index = sheetIDs.firstIndex(of: sheetID) else { return }
            if let pending = parent.sync.latest(for: sheetID), pending.origin != id,
               pending.serial > appliedSerial(of: sheetID),
               !pending.text.utf16.elementsEqual(expected.utf16) {
                // A peer can publish before this view's deferred adoption runs.
                // Do not adopt here: that clears actions while UndoManager is
                // invoking one. Normal synchronization will take the peer text.
                parent.session.objectEditError = "正文已在另一处变化，这一笔未撤销。"
                return
            }
            let ranges = segmentRanges(in: storage.mutableString)
            guard ranges.count == sheetIDs.count,
                  LibraryTextEditor.snapshot(storage.mutableString, range: ranges[index]).utf16.elementsEqual(expected.utf16),
                  range.location >= 0, range.length >= 0,
                  range.location <= ranges[index].length,
                  range.length <= ranges[index].length - range.location else {
                parent.session.objectEditError = "正文已在另一处变化，这一笔未撤销。"
                return
            }
            let absolute = NSRange(location: ranges[index].location + range.location, length: range.length)
            let previousSelection = textView.selectedRange()
            let removed = storage.mutableString.substring(with: absolute)
            let restored = (expected as NSString).replacingCharacters(in: range, with: original)
            textView.breakUndoCoalescing()
            isAITransaction = true
            textView.isReplacingObject = true
            undoManager.disableUndoRegistration()
            guard textView.shouldChangeText(in: absolute, replacementString: original) else {
                undoManager.enableUndoRegistration()
                textView.isReplacingObject = false
                isAITransaction = false
                return
            }
            storage.replaceCharacters(in: absolute, with: original)
            textView.didChangeText()
            let location = min(selection.location, storage.length)
            textView.setSelectedRange(NSRange(location: location,
                length: min(selection.length, storage.length - location)))
            undoManager.enableUndoRegistration()
            textView.isReplacingObject = false
            isAITransaction = false
            // Both directions use the same guarded transaction. Mixing a
            // manual AI undo with NSTextView's NSUndoTyping redo can retain the
            // longer pre-undo range and crash after restoring a shorter text.
            undoManager.registerUndo(withTarget: self) { target in
                target.undoAIReplacement(sheetID: sheetID,
                    range: NSRange(location: range.location, length: original.utf16.count),
                    replacing: restored, with: removed, selection: previousSelection, actionName: actionName)
            }
            undoManager.setActionName(actionName)
            textView.breakUndoCoalescing()
            publishNow(force: true)
        }

        // MARK: Editing

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }

        func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue],
                      replacementStrings: [String]?) -> Bool {
            if !isAITransaction, undoManager.isUndoing || undoManager.isRedoing,
               sheetIDs.contains(where: { sheetID in
                   guard let change = parent.sync.latest(for: sheetID) else { return false }
                   return change.origin != id && change.serial > appliedSerial(of: sheetID)
               }) {
                // Native typing undo also has stale offsets after another
                // window writes. Do not clear UndoManager while it is running.
                parent.session.objectEditError = "另一窗口刚更新了正文，这次撤销没有覆盖它。请同步后继续。"
                scheduleUpdate()
                return false
            }
            let ranges = affectedRanges.map(\.rangeValue)
            if let view = textView as? LibraryTextView, !view.hasMarkedText(), !view.isReplacingObject,
               undoManager.isUndoing == false, undoManager.isRedoing == false,
               ranges.count == 1, let replacement = replacementStrings?.first {
                if view.editTable(ranges[0], replacement: replacement) { return false }
                let expanded = view.expandedObjectRange(ranges[0])
                if expanded != ranges[0] {
                    view.replaceObjectCharacters(in: expanded, with: replacement, action: replacement.isEmpty ? "删除对象" : "编辑")
                    return false
                }
            }
            if sheetIDs.count > 1 {
                if replacementStrings?.contains(where: { $0.contains(MarkdownXL.sheetBreak) }) == true
                    || ranges.contains(where: touchesSeparator) {
                    // The rule between two sheets stays; 接合 and 分断 belong to the list.
                    NSSound.beep()
                    return false
                }
            }
            guard let replacementStrings else { return true }
            for (index, range) in ranges.enumerated() {
                let replacement = index < replacementStrings.count ? replacementStrings[index] : ""
                let edited = NSRange(location: range.location, length: (replacement as NSString).length)
                dirty = dirty.map { NSUnionRange($0, edited) } ?? edited
            }
            isEditingText = true
            return true
        }

        /// The caret never rests inside the rule between two sheets.
        func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRanges oldSelectedCharRanges: [NSValue],
                      toCharacterRanges newSelectedCharRanges: [NSValue]) -> [NSValue] {
            let oldRange = oldSelectedCharRanges.first?.rangeValue ?? NSRange(location: 0, length: 0)
            let objectRanges = newSelectedCharRanges.map { value in
                NSValue(range: (textView as? LibraryTextView)?.objectSelection(value.rangeValue, from: oldRange) ?? value.rangeValue)
            }
            guard sheetIDs.count > 1 else { return objectRanges }
            let separators = separatorRanges
            guard !separators.isEmpty else { return objectRanges }
            let old = oldSelectedCharRanges.first?.rangeValue.location ?? 0
            return objectRanges.map { value in
                let range = value.rangeValue
                guard range.length == 0,
                      let separator = separators.first(where: { range.location > $0.location && range.location < NSMaxRange($0) })
                else { return value }
                let location = range.location < old ? separator.location : NSMaxRange(separator)
                return NSValue(range: NSRange(location: location, length: 0))
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !isStyling else { return }
            cachedRanges = nil
            defer { isEditingText = false }
            // Composing text belongs to the input method until it is committed.
            if textView.hasMarkedText() { return }
            restyleDirty()
            schedulePublish()
            scheduleSelectionUpdate()
            updateFocusRange()
            if options.scrolling.isOn, !undoManager.isUndoing, !undoManager.isRedoing { keepCaretInPlace() }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isStyling else { return }
            // Moving the caret on purpose sets where 可变 holds the line next.
            if !isEditingText { variableAnchor = nil }
            scheduleSelectionUpdate()
            if !isEditingText { updateFocusRange() }
            if options.focus == .line { textView?.needsDisplay = true }
        }

        /// Beside a mark, typing takes the words' font and colour: what the
        /// input method composes there is not drawn small, faint or hidden.
        func textView(_ textView: NSTextView, shouldChangeTypingAttributes oldTypingAttributes: [String: Any] = [:],
                      toAttributes newTypingAttributes: [NSAttributedString.Key: Any] = [:]) -> [NSAttributedString.Key: Any] {
            guard let typing = newTypingAttributes[.libraryMarkTyping] as? LibraryMarkTyping else { return newTypingAttributes }
            var attributes = newTypingAttributes
            for key in [NSAttributedString.Key.libraryMarkTyping, .backgroundColor, .underlineStyle, .underlineColor,
                        .strikethroughStyle, .obliqueness] {
                attributes[key] = nil
            }
            attributes[.font] = typing.font
            attributes[.foregroundColor] = typing.color
            return attributes
        }

        private func schedulePublish() {
            guard !isAITransaction else { return }
            publishTask?.cancel()
            if publishDeadlineTask == nil {
                let deadline = maximumPublishDelay
                publishDeadlineTask = Task { [weak self] in
                    try? await Task.sleep(for: deadline)
                    guard !Task.isCancelled else { return }
                    self?.publishDeadlineTask = nil
                    // Committed characters are durable even during continuous
                    // typing; the input method keeps ownership of marked text.
                    self?.publishNow(force: true)
                }
            }
            // A long text is copied out whole to be published: it waits for a
            // longer pause, so writing in bursts does not stop for it.
            let delay: Duration = (textView?.textStorage?.length ?? 0) > TextStatisticsMemo.inlineLimit
                ? .seconds(1) : .milliseconds(300)
            publishTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                self?.publishNow()
            }
        }

        /// Writes each sheet that changed to the model and to the other editors.
        func publishNow(force: Bool = false) {
            guard !isAITransaction else { return }
            publishTask?.cancel()
            publishTask = nil
            if adoptingSheetID == nil {
                adoptPending()
                if !sheetIDs.contains(where: { sheetID in
                    guard let peer = parent.sync.latest(for: sheetID) else { return false }
                    return peer.origin != id && peer.serial > appliedSerial(of: sheetID)
                }) { parent.session.publicationError = nil }
            }
            guard let textView, let storage = textView.textStorage else { return }
            if !textView.hasMarkedText() || force {
                publishDeadlineTask?.cancel()
                publishDeadlineTask = nil
            }
            // Nothing written since the last publication: the text is not read.
            guard force || textRevision != publishedRevision else { return }
            let revision = textRevision
            // One sheet is read straight from the storage; several from a copy,
            // since their ranges must hold while each is written to the model.
            var text: NSString = sheetIDs.count > 1 ? storage.string as NSString : storage.mutableString
            if textView.hasMarkedText() {
                // Composing text belongs to the input method. Only when the
                // text must be written now (leaving, quitting) does what is
                // already committed go in, without the composition.
                guard force else { return }
                text = text.replacingCharacters(in: textView.markedRange(), with: "") as NSString
            }
            let ranges = segmentRanges(in: text)
            guard ranges.count == sheetIDs.count else { return }
            var changed = false
            var skippedPeer = false
            for (index, sheetID) in sheetIDs.enumerated() {
                if sheetID == adoptingSheetID { continue }
                var sheetText = text.substring(with: ranges[index])
                if let peer = parent.sync.latest(for: sheetID), peer.origin != id,
                   peer.serial > appliedSerial(of: sheetID) {
                    // Composition or an unsuccessful conflict checkpoint may
                    // postpone adoption. Never broadcast this stale buffer.
                    skippedPeer = true
                    parent.session.publicationError = "另一窗口已更新这篇文稿，请完成当前输入并核对同步结果后再捕获或备份。"
                    if lastPublished[sheetID].map({ !(sheetText as NSString).isEqual(to: $0) }) ?? true {
                        _ = preserveConflict(sheetText, sheetID: sheetID)
                    }
                    continue
                }
                // Compared as stored (UTF-16): a long sheet is not transcoded on every pause.
                let unchanged = lastPublished[sheetID].map { (sheetText as NSString).isEqual(to: $0) } ?? false
                guard !unchanged else {
                    // The model may have lost it (another save rolled back); it
                    // compares before writing, so this costs nothing otherwise.
                    if force {
                        parent.onPublish(sheetID, lastPublished[sheetID] ?? sheetText,
                                         counts[sheetID] ?? memo(for: sheetID).statistics(of: sheetText))
                    }
                    continue
                }
                // TextKit can return a foreign NSBigMutableString snapshot.
                // Normalize once at publication, outside the keystroke path:
                // model/SwiftUI equality and UTF-8 counts then use native storage
                // instead of repeatedly walking millions of Unicode scalars.
                sheetText = LibraryTextEditor.snapshot(text, range: ranges[index])
                lastPublished[sheetID] = sheetText
                let statistics = count(sheetText, sheet: sheetID, length: ranges[index].length)
                counts[sheetID] = statistics
                parent.sync.publish(sheetText, sheet: sheetID, origin: id)
                appliedSerials[sheetID] = parent.sync.latest(for: sheetID)?.serial ?? appliedSerials[sheetID]
                parent.onPublish(sheetID, sheetText, statistics)
                changed = true
            }
            if !textView.hasMarkedText(), !skippedPeer { publishedRevision = revision }
            if changed { reportCounts() }
        }

        private func memo(for sheetID: UUID) -> TextStatisticsMemo {
            if let memo = memos[sheetID] { return memo }
            let memo = TextStatisticsMemo()
            memos[sheetID] = memo
            return memo
        }

        /// A sheet's counts: now when it is short; a long sheet keeps its last
        /// counts until the new ones arrive from the background.
        private func count(_ text: String, sheet sheetID: UUID, length: Int) -> TextStatistics {
            let memo = memo(for: sheetID)
            countTasks[sheetID]?.cancel()
            countGenerations[sheetID, default: 0] &+= 1
            guard length > TextStatisticsMemo.inlineLimit else { return memo.statistics(of: text) }
            let generation = countGenerations[sheetID]
            // Delivered even when the editor has closed meanwhile; the 文库
            // keeps the counts only while the sheet still holds this text.
            let deliver = parent.onCount
            countTasks[sheetID] = Task { [weak self] in
                let statistics = await Task.detached(priority: .userInitiated) { memo.statistics(of: text) }.value
                guard !Task.isCancelled else { return }
                if let self {
                    guard self.countGenerations[sheetID] == generation else { return }
                    self.counts[sheetID] = statistics
                    self.reportCounts()
                }
                deliver(sheetID, text, statistics)
            }
            return counts[sheetID] ?? TextStatistics()
        }

        private func reportCounts() {
            guard parent.session.textView === textView else { return }
            let total = sheetIDs.reduce(TextStatistics()) { $0 + (counts[$1] ?? TextStatistics()) }
            parent.session.update(statistics: total, perSheet: sheetIDs.count > 1 ? counts : [:])
        }

        /// What was pushed for these sheets and not taken yet, taken now.
        func adoptPending() {
            guard !isAITransaction else { return }
            for sheetID in sheetIDs {
                guard let change = parent.sync.latest(for: sheetID), change.origin != id,
                      change.serial > appliedSerial(of: sheetID) else { continue }
                adopt(change, sheet: sheetID)
            }
        }

        /// Another editor wrote one of these sheets: take its text, keep the
        /// caret near where it was.
        func adopt(_ change: LibraryEditorSync.Change, sheet sheetID: UUID) {
            guard !isAITransaction, let textView, let storage = textView.textStorage, !textView.hasMarkedText(),
                  let index = sheetIDs.firstIndex(of: sheetID) else { return }
            let ranges = segmentRanges(in: textView.string as NSString)
            guard ranges.count == sheetIDs.count else { return }
            let incoming = LibraryTextEditor.cleaned(change.text)
            let range = ranges[index]
            let current = (textView.string as NSString).substring(with: range)
            if let baseline = lastPublished[sheetID],
               !(current as NSString).isEqual(to: baseline), !(current as NSString).isEqual(to: incoming) {
                guard preserveConflict(current, sheetID: sheetID) else { return }
                parent.session.objectEditError = "另一窗口更新了这篇文稿。本窗口尚未同步的文字已单独保存在正文历史，可以打开历史核对恢复。"
            }
            appliedSerials[sheetID] = change.serial
            lastPublished[sheetID] = incoming
            guard !(current as NSString).isEqual(to: incoming) else { return }
            let previousAdoption = adoptingSheetID
            adoptingSheetID = sheetID
            defer { adoptingSheetID = previousAdoption }
            // What the other sheets here hold goes out first.
            if sheetIDs.count > 1 { publishNow() }
            publishTask?.cancel()
            let selection = textView.selectedRange()
            let scroll = textView.enclosingScrollView?.contentView.bounds.origin
            let delta = (incoming as NSString).length - range.length
            isStyling = true
            storage.replaceCharacters(in: range, with: incoming)
            cachedRanges = nil
            isStyling = false
            let adopted = NSRange(location: range.location, length: (incoming as NSString).length)
            style(adopted)
            if incoming.contains("`") || current.contains("`") {
                styleLater(NSRange(location: NSMaxRange(adopted), length: storage.length - NSMaxRange(adopted)))
            }
            undoManager.removeAllActions()
            counts[sheetID] = count(incoming, sheet: sheetID, length: (incoming as NSString).length)
            let length = storage.length
            var location = selection.location
            if location >= NSMaxRange(range) {
                location += delta
            } else if location > range.location {
                location = min(location, range.location + (incoming as NSString).length)
            }
            textView.setSelectedRange(NSRange(location: min(max(0, location), length), length: 0))
            if let scroll, let clip = textView.enclosingScrollView?.contentView {
                clip.scroll(to: scroll)
                textView.enclosingScrollView?.reflectScrolledClipView(clip)
            }
            loadImages(in: NSRange(location: range.location, length: (incoming as NSString).length))
            reportCounts()
        }

        /// A genuine simultaneous edit must be durable before another window's
        /// text replaces it. Failure leaves the local editor untouched.
        private func preserveConflict(_ text: String, sheetID: UUID) -> Bool {
            let hash = LockedBundleStore.hash(text)
            guard archivedConflictHashes[sheetID] != hash else { return true }
            LibraryDocumentHistory.shared.record(sheetID: sheetID, title: MarkdownXL.title(of: text),
                before: lastPublished[sheetID] ?? text, text: text, checkpoint: true,
                reason: "另一窗口更新前的本机草稿")
            do {
                try LibraryDocumentHistory.shared.flush()
                archivedConflictHashes[sheetID] = hash
                return true
            } catch {
                parent.session.publicationError = error.localizedDescription
                parent.session.objectEditError = "另一窗口有更新，但本机草稿尚未保存，未覆盖当前文字：" + error.localizedDescription
                return false
            }
        }

        private func scheduleSelectionUpdate() {
            selectionTask?.cancel()
            selectionTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                self?.updateSelectionState()
            }
        }

        private func updateSelectionState() {
            guard let textView, parent.session.textView === textView else { return }
            let range = textView.selectedRange()
            guard let text = textView.textStorage?.mutableString, NSMaxRange(range) <= text.length else { return }
            var statistics: TextStatistics?
            let context: LibraryMarkupContext
            selectionCountTask?.cancel()
            let place = sheet(at: range.location)
            if range.length > 0 {
                let passage = text.substring(with: range)
                // Only sheets shown together have rules between them to leave out.
                let selected = sheetIDs.count > 1
                    ? passage.replacingOccurrences(of: LibraryTextEditor.separator, with: "\n") : passage
                if range.length <= TextStatisticsMemo.inlineLimit {
                    statistics = selectionMemo.statistics(of: selected)
                } else {
                    // A long passage is counted in the background; the counter shows it when ready.
                    let memo = selectionMemo, caret = range.location - (place?.start ?? 0), sheetID = place?.id
                    selectionCountTask = Task { [weak self] in
                        let counted = await Task.detached(priority: .userInitiated) { memo.statistics(of: selected) }.value
                        guard !Task.isCancelled, let self else { return }
                        self.parent.session.updateSelection(counted, context: .selection, caret: caret, sheetID: sheetID)
                    }
                }
                context = .selection
            } else {
                let line = text.lineRange(for: NSRange(location: range.location, length: 0))
                let content = text.substring(with: line).trimmingCharacters(in: .newlines)
                if content.trimmingCharacters(in: .whitespaces).isEmpty {
                    context = .emptyLine
                } else if MarkdownXL.headingLevel(content) != nil {
                    context = .heading
                } else {
                    context = .paragraph
                }
            }
            parent.session.updateSelection(statistics, context: context, caret: range.location - (place?.start ?? 0),
                                           sheetID: place?.id)
        }

        // MARK: Links

        private func openLink(at index: Int) -> Bool {
            guard let textView else { return false }
            let text = textView.string as NSString
            guard text.length > 0, index >= 0 else { return false }
            let location = min(index, text.length - 1)
            guard let block = textView.block(at: location), block.kind.hasInlineMarks else { return false }
            for span in MarkdownXL.inlineSpans(of: block, in: text)
            where NSLocationInRange(location, span.range) {
                guard let target = span.target,
                      !target.isEmpty || (span.kind == .wikiLink && span.fragment != nil) else { continue }
                switch span.kind {
                case .wikiLink:
                    parent.onOpenLink(.sheet(target + (span.fragment.map { "#" + $0 } ?? "")))
                    return true
                case .link, .image: parent.onOpenLink(.address(target)); return true
                case .tag: parent.onOpenLink(.tag(target)); return true
                default: continue
                }
            }
            return false
        }

        // MARK: 突出显示

        private func installFocus() {
            guard let textView, let manager = textView.textLayoutManager else { return }
            if options.focus == .sentence || options.focus == .paragraph {
                manager.renderingAttributesValidator = { [weak self] manager, fragment in
                    self?.fade(fragment, in: manager)
                }
            } else {
                manager.renderingAttributesValidator = nil
                manager.removeRenderingAttribute(.foregroundColor, for: manager.documentRange)
            }
            updateFocusRange(force: true)
            textView.needsDisplay = true
        }

        /// The sentence or paragraph around the caret.
        private func updateFocusRange(force: Bool = false) {
            guard let textView, options.focus == .sentence || options.focus == .paragraph else {
                focusRange = nil
                return
            }
            guard let text = textView.textStorage?.mutableString else { return }
            let caret = min(textView.selectedRange().location, text.length)
            let paragraph = text.lineRange(for: NSRange(location: caret, length: 0))
            var next = paragraph
            if options.focus == .sentence, paragraph.length > 0 {
                var found: NSRange?
                text.enumerateSubstrings(in: paragraph, options: [.bySentences, .substringNotRequired]) { _, range, enclosing, stop in
                    if caret >= enclosing.location, caret <= NSMaxRange(enclosing) {
                        found = range
                        stop.pointee = true
                    }
                }
                next = found ?? paragraph
            }
            guard force || next != focusRange else { return }
            focusRange = next
            guard let manager = textView.textLayoutManager else { return }
            manager.invalidateRenderingAttributes(for: manager.documentRange)
            textView.needsDisplay = true
        }

        /// Everything in the fragment outside the focus fades.
        private func fade(_ fragment: NSTextLayoutFragment, in manager: NSTextLayoutManager) {
            guard let content = manager.textContentManager else { return }
            let range = fragment.rangeInElement
            manager.removeRenderingAttribute(.foregroundColor, for: range)
            guard let focus = focusRange else { return }
            let start = content.offset(from: content.documentRange.location, to: range.location)
            let end = content.offset(from: content.documentRange.location, to: range.endLocation)
            let faded = style.palette.text.withAlphaComponent(style.palette.isDark ? 0.3 : 0.28)
            var parts: [NSRange] = []
            if start < focus.location { parts.append(NSRange(location: start, length: min(end, focus.location) - start)) }
            if end > NSMaxRange(focus) {
                let from = max(start, NSMaxRange(focus))
                parts.append(NSRange(location: from, length: end - from))
            }
            for part in parts where part.length > 0 {
                guard let from = content.location(content.documentRange.location, offsetBy: part.location),
                      let to = content.location(from, offsetBy: part.length),
                      let textRange = NSTextRange(location: from, end: to) else { continue }
                manager.addRenderingAttribute(.foregroundColor, value: faded, for: textRange)
            }
        }

        // MARK: 固定滚动

        private func setScrolling() {
            variableAnchor = nil
            updateBottomInset()
            if options.scrolling.isOn { keepCaretInPlace() }
        }

        /// Room after the last line, so it too can stand where the line is held.
        private func updateBottomInset() {
            guard let scrollView = textView?.enclosingScrollView else { return }
            let height = scrollView.contentView.bounds.height
            let held = options.scrolling.fraction ?? 0.5
            let bottom = options.scrolling.isOn ? (height * (1 - held)).rounded() : 0
            if abs(scrollView.contentInsets.bottom - bottom) > 1 { scrollView.contentInsets.bottom = bottom }
        }

        /// The line being written stays where 固定滚动 holds it.
        private func keepCaretInPlace() {
            guard let textView, let scrollView = textView.enclosingScrollView,
                  let manager = textView.textLayoutManager,
                  let location = manager.textSelections.first?.textRanges.first?.location else { return }
            var caret: CGRect?
            manager.enumerateTextSegments(in: NSTextRange(location: location), type: .standard,
                                          options: [.rangeNotRequired]) { _, frame, _, _ in
                caret = frame
                return false
            }
            guard let caret else { return }
            updateBottomInset()
            let clip = scrollView.contentView
            let height = clip.bounds.height
            let lineY = caret.midY + textView.textContainerOrigin.y
            let fraction: CGFloat
            if let fixed = options.scrolling.fraction {
                fraction = fixed
            } else {
                let anchor = variableAnchor ?? min(0.85, max(0.15, (lineY - clip.bounds.minY) / max(1, height)))
                variableAnchor = anchor
                fraction = anchor
            }
            let y = lineY - height * fraction
            isScrollingItself = true
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: max(0, y)))
            scrollView.reflectScrolledClipView(clip)
            isScrollingItself = false
        }

        private func didScroll() {
            if !isScrollingItself { variableAnchor = nil }
            parent.session.didScroll()
        }
    }
}
