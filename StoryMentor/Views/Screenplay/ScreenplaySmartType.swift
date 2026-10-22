import AppKit

/// Final Draft 13's Tab and Return, as observed in Final Draft itself. One
/// table drives both the keys and the hint in the status bar, so the hint
/// always says what the key will do.
nonisolated enum ScreenplayKeyFlow {
    /// Where the caret sits in its paragraph, in the terms Final Draft uses.
    struct Position: Equatable, Sendable {
        var baseType: FountainElementType
        /// Nothing but whitespace.
        var isEmpty: Bool
        /// A parenthetical with only its brackets, "()" or "（）".
        var isEmptyParenthetical = false
        /// At the end of the text, or just before a parenthetical's closing bracket.
        var atEnd: Bool
    }

    enum TabAction: Equatable, Sendable {
        /// Final Draft ignores Tab in the middle of a paragraph.
        case nothing
        /// A new paragraph of this element after the current one.
        case newParagraph(FountainElementType)
        /// A new parenthetical paragraph holding "()", caret inside.
        case newParenthetical
        /// An empty paragraph changes to this element in place.
        case change(FountainElementType)
        /// An empty paragraph becomes "()", caret inside.
        case changeToParenthetical
        /// An empty "()" becomes dialogue; the brackets go.
        case leaveParenthetical
        /// An element Final Draft does not have: step through the element list.
        case cycle
    }

    enum ReturnAction: Equatable, Sendable {
        /// Both halves keep the element.
        case split
        /// The element's next element, after the caret moves past a closing bracket.
        case nextElement
        /// The Elements chooser.
        case chooser
        case leaveParenthetical
    }

    static func handlesLikeFinalDraft(_ type: FountainElementType) -> Bool {
        switch type {
        case .general, .sceneHeading, .action, .character, .parenthetical,
             .dialogue, .dualDialogue, .transition, .shot: true
        default: false
        }
    }

    static func tab(_ position: Position) -> TabAction {
        guard handlesLikeFinalDraft(position.baseType) else { return .cycle }
        if position.baseType == .parenthetical, position.isEmpty || position.isEmptyParenthetical {
            return .leaveParenthetical
        }
        if position.isEmpty {
            switch position.baseType {
            case .action: return .change(.character)
            case .character, .dualDialogue: return .change(.transition)
            case .transition: return .change(.sceneHeading)
            case .sceneHeading, .shot: return .change(.action)
            case .dialogue: return .changeToParenthetical
            default: return .change(.general)
            }
        }
        guard position.atEnd else { return .nothing }
        switch position.baseType {
        case .general: return .newParagraph(.general)
        case .transition: return .newParagraph(.sceneHeading)
        case .parenthetical: return .newParagraph(.dialogue)
        case .character, .dualDialogue, .dialogue: return .newParenthetical
        default: return .newParagraph(.action)
        }
    }

    static func returnKey(_ position: Position) -> ReturnAction {
        if position.baseType == .parenthetical, position.isEmptyParenthetical { return .leaveParenthetical }
        if position.isEmpty { return .chooser }
        return position.atEnd ? .nextElement : .split
    }

    /// The element a Tab leads to, for the hint. Nil when Tab does nothing.
    static func tabTarget(_ position: Position) -> FountainElementType? {
        switch tab(position) {
        case .nothing, .cycle: nil
        case .newParagraph(let type), .change(let type): type
        case .newParenthetical, .changeToParenthetical: .parenthetical
        case .leaveParenthetical: .dialogue
        }
    }

    /// Final Draft's hint bar, in Chinese. `name` gives each element's
    /// display name; `next` is where Return goes from this element. Every
    /// hint but "Ready" ends with the held-⌘ tip, as in Final Draft.
    static func hint(
        _ position: Position,
        smartType: ScreenplaySmartType.Kind?,
        typedSmartType: Bool,
        next: String,
        name: (FountainElementType) -> String
    ) -> String {
        let keys: String
        if let smartType {
            let select = "选择" + smartType.title
            keys = typedSmartType
                ? "[Tab] \(select)，[Enter] \(select)，转到\(next)"
                : "[Tab] \(select)，[Enter] \(next)"
        } else if !handlesLikeFinalDraft(position.baseType) {
            return "就绪"
        } else if position.isEmpty {
            let tab = tabTarget(position).map(name) ?? name(position.baseType)
            keys = "[Tab] \(tab)，[Enter] 选择元素"
        } else if position.isEmptyParenthetical {
            keys = "[Tab] \(name(.dialogue))，[Enter] \(name(.dialogue))"
        } else if position.atEnd, let tab = tabTarget(position) {
            keys = "[Tab] \(name(tab))，[Enter] \(next)"
        } else {
            return "就绪"
        }
        return keys + "，按住 [Cmd] 显示元素"
    }

    /// Final Draft capitalises the first letter of action, dialogue and
    /// general text, and the first letter after a sentence ends, also inside
    /// a parenthetical ("(ext. Yard"). `before` is the paragraph up to the caret.
    static func capitalizesLetter(in type: FountainElementType, after before: String) -> Bool {
        switch type {
        case .action, .dialogue, .general, .parenthetical: break
        default: return false
        }
        let trimmed = before.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return type != .parenthetical }
        guard before.last == " ", let end = trimmed.last else { return false }
        return end == "." || end == "?" || end == "!"
    }

    /// Final Draft's held-⌘ hint, built from the element shortcuts the
    /// author has. `control` is the ⌘⌃ page.
    @MainActor static func heldModifierHint(
        _ styles: [ScreenplayElementStyleDefinition],
        control: Bool
    ) -> String? {
        let entries = styles.compactMap { style -> (String, String)? in
            let key = style.shortcutKey.trimmingCharacters(in: .whitespaces).uppercased()
            guard key.count == 1, style.shortcutUsesCommand, style.shortcutUsesControl == control,
                  !style.shortcutUsesOption, !style.shortcutUsesShift else { return nil }
            return (key, style.displayName)
        }
        .sorted { $0.0 < $1.0 }
        guard !entries.isEmpty else { return nil }
        let list = entries.map { "[\($0.0)] \($0.1)" }.joined(separator: " ")
        return control ? list : list + "，按住 [Cmd+Control] 显示更多元素"
    }
}

/// Final Draft's SmartType: the lists, what the caret is completing, and what
/// accepting a suggestion inserts. Pure, so every rule is unit-tested.
nonisolated enum ScreenplaySmartType {
    enum Kind: Equatable, Sendable {
        case character, characterExtension, sceneIntro, location, timeOfDay, transition

        var title: String {
            switch self {
            case .character: "人物"
            case .characterExtension: "人物扩展"
            case .sceneIntro: "内外景"
            case .location: "地点"
            case .timeOfDay: "时间"
            case .transition: "转场"
            }
        }
    }

    /// The token being completed: it starts at `tokenStart` (UTF-16 offset
    /// in the line) and runs to the caret.
    struct Context: Equatable, Sendable {
        var kind: Kind
        var tokenStart: Int
        var typed: String
    }

    struct Lists: Sendable {
        var characters: [String] = []
        var locations: [String] = []
        var extensions: [String] = []
        var intros: [String] = []
        var times: [String] = []
        var transitions: [String] = []
        var alphabetical = true
        var prefersCJK = false
        /// "Guess next character": listed first when it fits what was typed.
        var preferredCharacter: String?
    }

    // Final Draft 13's own lists, in its order, with the Chinese forms this
    // app writes (`内. 房间 - 夜`).
    static let latinIntros = ["INT", "EXT", "I/E"]
    static let chineseIntros = ["内", "外", "内/外"]
    static let latinTimes = ["DAY", "NIGHT", "AFTERNOON", "MORNING", "EVENING", "LATER",
                             "MOMENTS LATER", "CONTINUOUS", "THE NEXT DAY", "MAGIC HOUR",
                             "DAWN", "DUSK", "SAME", "SAME TIME"]
    static let chineseTimes = ["日", "夜", "午后", "晨", "傍晚", "稍后", "片刻后", "连续",
                               "次日", "黄昏", "黎明", "深夜", "同时", "同一时间"]
    static let latinTransitions = ["CUT TO:", "FADE IN:", "FADE OUT.", "FADE TO:", "DISSOLVE TO:",
                                   "BACK TO:", "MATCH CUT TO:", "JUMP CUT TO:", "FADE TO BLACK.",
                                   "SMASH CUT TO:", "CUT TO BLACK.", "TIME CUT:"]
    static let chineseTransitions = ["切至：", "淡入：", "淡出。", "淡出至：", "叠化至：",
                                     "切回：", "匹配剪辑至：", "跳切至：", "淡出至黑场。",
                                     "硬切至：", "切至黑场。", "时间剪辑："]
    static let latinExtensions = ["V.O.", "O.S.", "O.C.", "CONT'D", "SUBTITLE", "TEXT"]
    static let chineseExtensions = ["画外音", "旁白", "画外", "续", "字幕"]

    private static let introPrefixes = [
        "INT./EXT.", "INT/EXT.", "EXT./INT.", "I/E.", "INT.", "EXT.", "EST.",
        "内/外.", "外/内.", "内.", "外.", "内外景", "内景", "外景"
    ]
    private static let timeSeparators = [" - ", " – ", " — "]

    /// What the caret is completing. `line` is the paragraph text before the caret.
    static func context(baseType: FountainElementType, line: String) -> Context? {
        let value = line as NSString
        switch baseType {
        case .character, .dualDialogue:
            let open = value.rangeOfCharacter(from: CharacterSet(charactersIn: "(（"), options: .backwards)
            if open.location != NSNotFound {
                let after = value.substring(from: open.location)
                guard !after.contains(")"), !after.contains("）"),
                      !value.substring(to: open.location).trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                return Context(kind: .characterExtension, tokenStart: open.location, typed: after)
            }
            let start = leadingWhitespace(in: line)
            return Context(kind: .character, tokenStart: start, typed: value.substring(from: start))
        case .transition:
            let start = leadingWhitespace(in: line)
            return Context(kind: .transition, tokenStart: start, typed: value.substring(from: start))
        case .sceneHeading:
            let start = leadingWhitespace(in: line)
            let rest = value.substring(from: start)
            guard let introLength = introLength(in: rest) else {
                guard !rest.contains(" ") else { return nil }
                return Context(kind: .sceneIntro, tokenStart: start, typed: rest)
            }
            let afterIntro = start + introLength
            if let separator = timeSeparators.compactMap({ separator -> NSRange? in
                let found = value.range(of: separator, options: .backwards)
                return found.location != NSNotFound && found.location >= afterIntro ? found : nil
            }).max(by: { $0.location < $1.location }) {
                let tokenStart = NSMaxRange(separator)
                return Context(kind: .timeOfDay, tokenStart: tokenStart, typed: value.substring(from: tokenStart))
            }
            return Context(kind: .location, tokenStart: afterIntro, typed: value.substring(from: afterIntro))
        default:
            return nil
        }
    }

    /// Length of a scene intro and the spaces after it, when the line has one.
    static func introLength(in text: String) -> Int? {
        let upper = text.uppercased()
        for prefix in introPrefixes where upper.hasPrefix(prefix) {
            let rest = upper.dropFirst(prefix.count)
            let spaces = rest.prefix { $0 == " " }.count
            // "内景房间" is not an intro followed by a location.
            guard spaces > 0 else { continue }
            return ((prefix as NSString).length + spaces)
        }
        return nil
    }

    /// The location of a scene heading: after the intro, before the time.
    static func location(inHeading heading: String) -> String? {
        let text = heading.trimmingCharacters(in: .whitespaces)
        guard let introLength = introLength(in: text) else { return nil }
        var rest = (text as NSString).substring(from: introLength)
        for separator in timeSeparators {
            if let range = rest.range(of: separator) { rest = String(rest[..<range.lowerBound]) }
        }
        let location = rest.trimmingCharacters(in: .whitespaces)
        return location.isEmpty ? nil : location
    }

    /// The suggestions for this token, best first.
    static func candidates(for context: Context, lists: Lists) -> [String] {
        let typed = context.typed
        let source: [String]
        switch context.kind {
        case .character:
            source = ordered(lists.characters, alphabetical: lists.alphabetical)
        case .location:
            source = ordered(lists.locations, alphabetical: true)
        case .characterExtension:
            let fullWidth = typed.hasPrefix("（")
            let own = fullWidth ? chineseExtensions : latinExtensions
            let other = fullWidth ? latinExtensions : chineseExtensions
            let stored = lists.extensions.map { stripBrackets($0) }
            source = (own + other + stored).map { fullWidth ? "（\($0)）" : "(\($0))" }
        case .sceneIntro:
            source = scriptOrdered(latinIntros, chineseIntros, stored: lists.intros.map {
                $0.hasSuffix(".") ? String($0.dropLast()) : $0
            }, typed: typed, prefersCJK: lists.prefersCJK)
        case .timeOfDay:
            source = scriptOrdered(latinTimes, chineseTimes, stored: lists.times, typed: typed, prefersCJK: lists.prefersCJK)
        case .transition:
            source = scriptOrdered(latinTransitions, chineseTransitions, stored: lists.transitions, typed: typed, prefersCJK: lists.prefersCJK)
        }
        let key = typed.uppercased()
        var seen = Set<String>()
        let matches = source.filter { candidate in
            let upper = candidate.uppercased()
            guard !candidate.isEmpty, seen.insert(upper).inserted else { return false }
            if context.kind == .sceneIntro { return (upper + ".").hasPrefix(key) }
            return upper.hasPrefix(key)
        }
        var reordered = matches
        if context.kind == .character, let preferred = lists.preferredCharacter?.uppercased(),
           let index = reordered.firstIndex(where: { $0.uppercased() == preferred }) {
            reordered.insert(reordered.remove(at: index), at: 0)
        }
        // What the writer already typed in full stays first, so Return
        // keeps the name instead of taking a longer one.
        if let exact = reordered.firstIndex(where: { $0.uppercased() == key }), exact > 0 {
            reordered.insert(reordered.remove(at: exact), at: 0)
        }
        return reordered
    }

    /// What accepting `candidate` puts in place of the token.
    static func insertion(for candidate: String, kind: Kind, viaTab: Bool) -> String {
        switch kind {
        case .sceneIntro: candidate + ". "
        case .location: viaTab ? candidate + " - " : candidate
        default: candidate
        }
    }

    /// Accepting by Tab opens the next list of the heading.
    static func chainedKind(after kind: Kind, viaTab: Bool) -> Kind? {
        guard viaTab else { return nil }
        switch kind {
        case .sceneIntro: return .location
        case .location: return .timeOfDay
        default: return nil
        }
    }

    /// The grey remainder drawn after the caret.
    static func ghost(for candidate: String, typed: String) -> String {
        let count = typed.count
        guard candidate.uppercased().hasPrefix(typed.uppercased()), candidate.count > count else {
            return ""
        }
        return String(candidate.dropFirst(count))
    }

    /// Stored names from older builds include half-typed cues ("张" while
    /// typing "张三"). Drop a stored name that only exists as the start of a
    /// longer one and never appears as a cue.
    static func cleanedStoredNames(_ stored: [String], documentNames: [String]) -> [String] {
        let all = stored + documentNames
        let cues = Set(documentNames.map { $0.uppercased() })
        return stored.filter { name in
            let upper = name.uppercased()
            if cues.contains(upper) { return true }
            return !all.contains { $0.count > name.count && $0.uppercased().hasPrefix(upper) }
        }
    }

    private static func ordered(_ values: [String], alphabetical: Bool) -> [String] {
        alphabetical ? values.sorted { $0.uppercased() < $1.uppercased() } : values
    }

    private static func scriptOrdered(_ latin: [String], _ chinese: [String], stored: [String],
                                      typed: String, prefersCJK: Bool) -> [String] {
        let cjk = typed.isEmpty ? prefersCJK : containsCJK(typed)
        return cjk ? chinese + stored + latin : latin + stored + chinese
    }

    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) }
    }

    private static func stripBrackets(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet(charactersIn: "()（） "))
    }

    private static func leadingWhitespace(in line: String) -> Int {
        (line as NSString).length - (line.drop { $0 == " " || $0 == "\t" } as Substring).utf16.count
    }
}

/// Final Draft's floating lists: the SmartType suggestions and the Elements
/// chooser. The panel never takes key status; the paper keeps the caret and
/// the input method, and routes Up, Down, Tab, Return and Esc here.
@MainActor
final class ScreenplayPickerPanel: NSPanel {
    struct Row: Equatable {
        var key: String?
        var title: String
    }

    private let list = ScreenplayPickerListView()
    private let scroll = NSScrollView()
    private(set) var rows: [Row] = []
    private(set) var highlighted = 0
    var onPick: ((Int) -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                   styleMask: [.titled, .utilityWindow, .hudWindow, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isRestorable = false
        animationBehavior = .none
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = list
        contentView = scroll
        list.onPick = { [weak self] row in self?.onPick?(row) }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var highlightedRow: Row? { rows.indices.contains(highlighted) ? rows[highlighted] : nil }

    /// Shows the list just below `caret` (screen coordinates), above it when
    /// the screen has no room below.
    func show(title: String, rows: [Row], highlighted: Int, below caret: NSRect, parent: NSWindow) {
        self.title = title
        self.rows = rows
        self.highlighted = min(max(0, highlighted), max(0, rows.count - 1))
        list.typography = InterfaceTypography.read(from: EditorPreferences.defaults)
        list.rows = rows
        list.highlighted = self.highlighted
        let font = list.font
        let widest = rows.map { row in
            (ScreenplayPickerListView.label(row) as NSString).size(withAttributes: [.font: font]).width
        }.max() ?? 80
        let width = min(max(widest + 34, 150), 380)
        let visible = CGFloat(min(rows.count, 10))
        let contentHeight = visible * list.rowHeight + 6
        list.frame = NSRect(x: 0, y: 0, width: width,
                            height: CGFloat(rows.count) * list.rowHeight + 6)
        let frame = frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: contentHeight))
        setFrame(NSRect(origin: .zero, size: frame.size), display: false)
        place(below: caret, screen: parent.screen)
        if parent !== self.parent {
            self.parent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
        }
        orderFront(nil)
        list.scrollHighlightVisible()
        list.needsDisplay = true
    }

    /// Keeps the list under the caret when the paper scrolls.
    func place(below caret: NSRect, screen: NSScreen?) {
        var origin = NSPoint(x: caret.minX, y: caret.minY - 4 - frame.height)
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            if origin.y < area.minY { origin.y = caret.maxY + 4 }
            origin.x = min(max(area.minX, origin.x), area.maxX - frame.width)
        }
        setFrameOrigin(origin)
    }

    func moveHighlight(by delta: Int) {
        guard !rows.isEmpty else { return }
        highlighted = min(max(0, highlighted + delta), rows.count - 1)
        list.highlighted = highlighted
        list.scrollHighlightVisible()
        list.needsDisplay = true
    }

    func dismiss() {
        guard isVisible || parent != nil else { return }
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

@MainActor
private final class ScreenplayPickerListView: NSView {
    var typography = InterfaceTypography()
    var font: NSFont { typography.nativeFont(size: 13) }
    var rowHeight: CGFloat { max(20 * typography.effectiveScale, font.ascender - font.descender + font.leading + 4) }
    var rows: [ScreenplayPickerPanel.Row] = []
    var highlighted = 0
    var onPick: ((Int) -> Void)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func label(_ row: ScreenplayPickerPanel.Row) -> String {
        row.key.map { "[\($0)]  \(row.title)" } ?? row.title
    }

    override func draw(_ dirtyRect: NSRect) {
        for (index, row) in rows.enumerated() {
            let rect = NSRect(x: 3, y: 3 + CGFloat(index) * rowHeight,
                              width: bounds.width - 6, height: rowHeight)
            guard rect.intersects(dirtyRect) else { continue }
            if index == highlighted {
                NSColor.selectedContentBackgroundColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: index == highlighted ? NSColor.white : NSColor.white.withAlphaComponent(0.88)
            ]
            (Self.label(row) as NSString).draw(at: NSPoint(x: rect.minX + 8, y: rect.minY + 2), withAttributes: attributes)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int((point.y - 3) / rowHeight)
        guard rows.indices.contains(index) else { return }
        highlighted = index
        needsDisplay = true
        onPick?(index)
    }

    func scrollHighlightVisible() {
        scrollToVisible(NSRect(x: 0, y: CGFloat(highlighted) * rowHeight,
                               width: bounds.width, height: rowHeight + 6))
    }
}
