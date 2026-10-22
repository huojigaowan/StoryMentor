import AppKit
import SwiftUI

enum ScreenplayEditorPalette {
    // Surrounding chrome keeps semantic AppKit colors so the native split view
    // still follows the system appearance.
    static let workspace = Color(nsColor: .underPageBackgroundColor)
    static let chrome = Color(nsColor: .controlBackgroundColor)
    static let statusBar = Color(nsColor: .windowBackgroundColor)
    static let background = workspace

    static let workspaceNSColor = NSColor.underPageBackgroundColor

    // 纸色由作者在 macOS 颜色面板里选（ScreenplayPaperColor），这里是没有选过时的颜色。
    // 固定纸色与深墨色配对，避免深色系统外观下自动翻成浅色文字。仅用于屏幕，导出始终是白纸。
    static let pageNSColor = ScreenplayPaperColor.white.paper
    static let page = Color(nsColor: pageNSColor)
    static let primaryText = NSColor(srgbRed: 0.11, green: 0.10, blue: 0.08, alpha: 1)
    static let emphasizedText = NSColor(srgbRed: 0.11, green: 0.10, blue: 0.08, alpha: 1)
    static let secondaryText = NSColor(srgbRed: 0.42, green: 0.38, blue: 0.33, alpha: 1)
    static let insertionPoint = NSColor.controlAccentColor
}

extension NSAttributedString.Key {
    static let screenplayElementStyleID = NSAttributedString.Key(
        "StoryMentor.ScreenplayElementStyleID"
    )
    static let screenplayExplicitElementStyleID = NSAttributedString.Key(
        "StoryMentor.ScreenplayExplicitElementStyleID"
    )
}

/// Value-state boundary between the AppKit text system and SwiftUI chrome.
/// Keeping this explicit makes the element shown in the toolbar follow every
/// caret move instead of relying on observation through an imperative bridge.
struct FountainCursorContext: Equatable {
    let elementID: String
    let elementName: String
    let nextElementID: String
    let nextElementName: String
    let paragraphIndex: Int
    let selectedRange: NSRange

    static let action = FountainCursorContext(
        elementID: ScreenplayElementStyleID.action,
        elementName: FountainElementType.action.rawValue,
        nextElementID: ScreenplayElementStyleID.character,
        nextElementName: FountainElementType.character.rawValue,
        paragraphIndex: 0,
        selectedRange: NSRange(location: 0, length: 0)
    )
}

enum FountainElementMenuPolicy {
    static func defaultStyleID(
        predictedStyleID: String,
        availableStyleIDs: [String]
    ) -> String? {
        availableStyleIDs.contains(predictedStyleID)
            ? predictedStyleID
            : availableStyleIDs.first
    }
}

@MainActor
@Observable
final class FountainEditorController {
    private(set) var currentElementID = ScreenplayElementStyleID.action
    private(set) var currentElementName = "动作"
    private(set) var nextElementID = ScreenplayElementStyleID.character
    private(set) var nextElementName = "人物"
    private(set) var currentParagraphIndex = 0
    private(set) var currentPage = 1
    private(set) var pageCount = 1
    private(set) var selectedRange = NSRange(location: 0, length: 0)
    /// Final Draft's hint bar: what Tab and Return do at the caret.
    private(set) var inputHint = "就绪"
    /// The element shortcuts, shown while ⌘ or ⌘⌃ is held.
    private(set) var heldModifierHint: String?

    @ObservationIgnored
    fileprivate weak var coordinator: FountainTextEditor.Coordinator?

    fileprivate func setInputHint(_ hint: String) {
        if inputHint != hint { inputHint = hint }
    }

    fileprivate func setHeldModifierHint(_ hint: String?) {
        if heldModifierHint != hint { heldModifierHint = hint }
    }

    func applyElement(_ styleID: String) {
        coordinator?.applyElement(styleID, paragraphIndex: currentParagraphIndex)
    }

    func showElementMenu() {
        coordinator?.showElementMenu()
    }

    func focusEditor() {
        coordinator?.focusEditor()
    }

    fileprivate func updateCursor(
        elementID: String,
        elementName: String,
        nextElementID: String,
        nextElementName: String,
        paragraphIndex: Int
    ) {
        let range = coordinator?.textView?.selectedRange() ?? NSRange(location: 0, length: 0)
        if selectedRange != range { selectedRange = range }
        if let paper = coordinator?.textView as? ScreenplayPaperTextView,
           !paper.isAcceptingGhostCompletion {
            let page = paper.caretPage
            let count = paper.paperPageCount
            if currentPage != page { currentPage = page }
            if pageCount != count { pageCount = count }
        }
        guard currentElementID != elementID
                || currentElementName != elementName
                || self.nextElementID != nextElementID
                || self.nextElementName != nextElementName
                || currentParagraphIndex != paragraphIndex else {
            return
        }
        currentElementID = elementID
        currentElementName = elementName
        self.nextElementID = nextElementID
        self.nextElementName = nextElementName
        currentParagraphIndex = paragraphIndex
    }

    /// Forces the AppKit-owned live buffer into SwiftUI before navigation,
    /// AI actions, import, or view dismissal.
    func flushEditing() -> String? {
        coordinator?.flushPendingChanges()
    }

    func insertElement(_ styleID: String) {
        coordinator?.insertElement(styleID)
    }

    var pageSlices: [ScreenplayPageSlice] {
        (coordinator?.textView as? ScreenplayPaperTextView)?.pageSlices ?? []
    }
    func selectRange(_ range: NSRange) {
        guard let view = coordinator?.textView else { return }
        let length = (view.string as NSString).length
        let start = min(max(0, range.location), length)
        let safe = NSRange(location: start, length: min(max(0, range.length), length - start))
        view.setSelectedRange(safe)
        view.scrollRangeToVisible(safe)
        coordinator?.updateCurrentElement()
    }
    func replaceRange(_ range: NSRange, with replacement: String) {
        coordinator?.replaceRange(range, with: replacement)
    }

    func applySelectionRevision(_ snapshot: ScreenplaySelectionSnapshot, proposal: String, documentID: UUID) throws {
        guard let coordinator, let textView = coordinator.textView, textView.isEditable else {
            throw WorkbenchError.message("当前剧本不可编辑。")
        }
        try snapshot.validate(documentID: documentID, text: textView.string)
        guard coordinator.replaceRange(snapshot.range, with: proposal) else {
            throw WorkbenchError.message("未能替换所选内容，原稿未更改。")
        }
        coordinator.screenplayUndoManager.setActionName("AI 修改所选剧本")
    }

    /// Adopts a reviewed creative candidate, or its inverse, only against the
    /// exact captured buffer. The caller validates project/document identity.
    /// A whole scene or episode uses the same path without a selection cap.
    func applyCreativeReplacement(baseline: String, range: NSRange, replacement: String, actionName: String) throws {
        let coordinator = try validatedCreativeCoordinator(baseline: baseline, range: range)
        guard coordinator.replaceRange(range, with: replacement) else {
            throw WorkbenchError.message("未能采用试稿，原稿未更改。")
        }
        coordinator.screenplayUndoManager.setActionName(actionName)
    }

    /// The durable commit stays synchronous on the main actor. Only a fully
    /// committed candidate enters native undo history; a failed save restores
    /// the attributed buffer without deleting the author's older undo/redo.
    func applyCreativeReplacementTransaction(
        baseline: String, range: NSRange, replacement: String, actionName: String,
        elementChoices: [ProposalElementChoice] = [],
        commit: () throws -> Void
    ) throws {
        let coordinator = try validatedCreativeCoordinator(baseline: baseline, range: range)
        try coordinator.replaceCreativeRange(range, with: replacement, actionName: actionName,
                                             elementChoices: elementChoices, commit: commit)
    }

    /// IME composition still owns the buffer; no buffer switch may happen now.
    var hasMarkedText: Bool {
        coordinator?.textView?.hasMarkedText() ?? false
    }

    private func validatedCreativeCoordinator(baseline: String, range: NSRange) throws -> FountainTextEditor.Coordinator {
        guard let coordinator, let textView = coordinator.textView, textView.isEditable else {
            throw WorkbenchError.message("当前剧本不可编辑。")
        }
        guard !textView.hasMarkedText() else {
            throw WorkbenchError.message("请先完成正在输入的文字，再采用试稿。")
        }
        guard textView.string.utf16.elementsEqual(baseline.utf16) else {
            throw WorkbenchError.message("正文已改变，请根据当前正文重新试写；原稿未更改。")
        }
        let length = baseline.utf16.count
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= length, range.length <= length - range.location,
              let swiftRange = Range(range, in: baseline), NSRange(swiftRange, in: baseline) == range,
              ScreenplayTextLayoutGeometry.textRange(range, in: textView) != nil else {
            throw WorkbenchError.message("试稿范围不再有效，原稿未更改。")
        }
        return coordinator
    }

    /// Adoption commits the model synchronously. Reflect it in TextKit before
    /// a subsequent selection or flush can read the previous live buffer.
    func presentExternalText(_ text: String, selecting range: NSRange) {
        guard let coordinator else { return }
        coordinator.replaceExternalText(text)
        coordinator.applyStyles()
        selectRange(range)
    }
    func checkSpelling() {
        guard let view = coordinator?.textView else { return }
        view.window?.makeFirstResponder(view)
        view.isContinuousSpellCheckingEnabled = true
        view.showGuessPanel(nil)
        view.checkSpelling(nil)
    }
    func lookupSelection() {
        guard let view = coordinator?.textView else { return }
        view.window?.makeFirstResponder(view)
        let range = view.selectedRange().length > 0 ? view.selectedRange() : view.selectionRange(forProposedRange: view.selectedRange(), granularity: .selectByWord)
        let word = (view.string as NSString).substring(with: range)
        guard !word.isEmpty, let escaped = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "dict://" + escaped) else { return }
        NSWorkspace.shared.open(url)
    }
}

/// Marks a proposal buffer: the fixed formal text on either side of the
/// candidate window, and the formal excerpt the window replaces. Edits outside
/// the window are refused, so the formal text shown around a trial is exact.
struct ProposalEditingFrame: Equatable {
    let prefixUTF16: Int
    let suffixUTF16: Int
    let original: String

    func window(length: Int) -> NSRange {
        NSRange(location: min(prefixUTF16, length), length: max(0, length - prefixUTF16 - suffixUTF16))
    }

    func allows(_ range: NSRange, length: Int) -> Bool {
        let window = window(length: length)
        return range.location >= window.location && NSMaxRange(range) <= NSMaxRange(window)
    }
}

struct FountainTextEditor: NSViewRepresentable, Equatable {
    @Binding var text: String
    @Binding var paragraphAssignments: [ScreenplayParagraphElementAssignment]
    @Binding var cursorContext: FountainCursorContext
    let elementStyles: [ScreenplayElementStyleDefinition]
    let controller: FountainEditorController
    let focusSceneIndex: Int
    var zoomScale = 1.0
    var isEditable = true
    var showsInvisibleCharacters = false
    var studioSession: ScreenplayStudioSession?
    var documentOptionsOverride: ScreenplayDocumentOptions?
    var productionOptionsOverride: ScreenplayProductionOptions?
    var sceneIDsOverride: [String]?
    var documentTitleOverride: String?
    var proposalFrame: ProposalEditingFrame?
    var onRefusedEdit: (() -> Void)?
    /// Height of controls floating over the bottom of the page. The scroll
    /// view keeps the caret and the trial window above them.
    var bottomOverlayInset: CGFloat = 0
    /// The paper colour on screen; export ignores it.
    var paperColor = ScreenplayPaperColor.white
    /// 打字机：启用后打字时光标所在行保持在可见区域约三分之一处；标记随光标移动。
    var typewriterEnabled = false
    var typewriterMark: ScreenplayTypewriterMark = .line
    /// Esc 在专注模式下退出专注；返回是否已处理。
    var onExitFocusMode: (() -> Bool)?
    /// 结构线：段落标题在页边连成竖线。
    var showsStructureLines = false

    /// Cursor moves must not call updateNSView. That pass restyles the paper
    /// and is the full-screen flash on click. Live options stay in the check
    /// so a margin edit still reaches the text view.
    static func == (lhs: FountainTextEditor, rhs: FountainTextEditor) -> Bool {
        lhs.text == rhs.text
            && lhs.paragraphAssignments == rhs.paragraphAssignments
            && lhs.elementStyles == rhs.elementStyles
            && lhs.focusSceneIndex == rhs.focusSceneIndex
            && lhs.zoomScale == rhs.zoomScale
            && lhs.isEditable == rhs.isEditable
            && lhs.showsInvisibleCharacters == rhs.showsInvisibleCharacters
            && lhs.typewriterEnabled == rhs.typewriterEnabled
            && lhs.typewriterMark == rhs.typewriterMark
            && lhs.showsStructureLines == rhs.showsStructureLines
            && lhs.documentOptionsOverride == rhs.documentOptionsOverride
            && lhs.productionOptionsOverride == rhs.productionOptionsOverride
            && lhs.sceneIDsOverride == rhs.sceneIDsOverride
            && lhs.documentTitleOverride == rhs.documentTitleOverride
            && lhs.proposalFrame == rhs.proposalFrame
            && lhs.bottomOverlayInset == rhs.bottomOverlayInset
            && lhs.paperColor == rhs.paperColor
            && lhs.studioSession === rhs.studioSession
            && lhs.controller === rhs.controller
            && lhs.studioSession?.workspace.documentOptionsData == rhs.studioSession?.workspace.documentOptionsData
            && lhs.studioSession?.workspace.productionOptionsData == rhs.studioSession?.workspace.productionOptionsData
            && lhs.studioSession?.project.projectFormat == rhs.studioSession?.project.projectFormat
    }

    func makeCoordinator() -> Coordinator {
        let coordinator = Coordinator(self)
        controller.coordinator = coordinator
        return coordinator
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = ScreenplayEditorPalette.workspaceNSColor
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomOverlayInset, right: 0)

        let textView = ScreenplayPaperTextView.makeTextKit2(frame: .zero)
        textView.delegate = context.coordinator
        textView.isRichText = true
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: ScreenplayDocumentOptions.a4Height * zoomScale)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainerInset = NSSize(width: 72 * zoomScale, height: 72 * zoomScale)
        textView.zoomScale = zoomScale
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        // The content manager owns viewport layout. Custom page regions and
        // application completion remain native TextKit 2 clients.
        textView.paperColor = paperColor
        textView.textColor = ScreenplayEditorPalette.primaryText
        textView.insertionPointColor = ScreenplayEditorPalette.insertionPoint
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor.selectedTextBackgroundColor,
            .foregroundColor: NSColor.selectedTextColor
        ]
        textView.setAccessibilityLabel(proposalFrame == nil
            ? "剧本正文，可自由编辑"
            : "试稿纸面：正式稿保持不变，只能修改标为试稿的段落")
        textView.usesFindBar = true
        textView.string = text
        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.lastRepresentedText = text
        controller.coordinator = context.coordinator
        context.coordinator.attach(to: textView)
        context.coordinator.configureStudio()
        context.coordinator.adoptKnownCharacterNames()
        if context.coordinator.paragraphCache.needsOffMainFullParse(text: text, edit: nil) {
            context.coordinator.scheduleFullParseOffMain(text)
        } else {
            context.coordinator.paragraphCache.replaceAll(text)
            context.coordinator.applyStyles()
        }
        context.coordinator.focus(scene: focusSceneIndex)
        context.coordinator.updateCurrentElement()
        context.coordinator.updateProposalMarks()
        return scrollView
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.dismissPicker()
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        controller.coordinator = context.coordinator
        context.coordinator.isInsideRepresentableUpdate = true
        defer { context.coordinator.isInsideRepresentableUpdate = false }
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if let paper = textView as? ScreenplayPaperTextView, paper.showsStructureLines != showsStructureLines {
            paper.showsStructureLines = showsStructureLines
            paper.needsDisplay = true
        }
        let typewriterStyle: ScreenplayTypewriterMark = typewriterEnabled ? typewriterMark : .none
        if let paper = textView as? ScreenplayPaperTextView, paper.typewriterMarkStyle != typewriterStyle {
            paper.typewriterMarkStyle = typewriterStyle
        }
        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
        }
        if abs(scrollView.contentInsets.bottom - bottomOverlayInset) > 0.5 {
            scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomOverlayInset, right: 0)
        }
        if let paper = textView as? ScreenplayPaperTextView, paper.showsDocumentInvisibles != showsInvisibleCharacters {
            paper.showsDocumentInvisibles = showsInvisibleCharacters
            paper.needsDisplay = true
        }
        if let paper = textView as? ScreenplayPaperTextView, paper.paperColor != paperColor {
            paper.paperColor = paperColor
        }

        var needsStyleRefresh = context.coordinator.configureStudio()
        let receivedExternalText = text != context.coordinator.lastRepresentedText
        if receivedExternalText {
            if textView.string == text {
                context.coordinator.lastRepresentedText = text
            } else {
                let restyleNow = context.coordinator.replaceExternalText(text)
                if restyleNow { needsStyleRefresh = true }
            }
        }
        let assignmentsChanged = context.coordinator.lastAssignments
            != paragraphAssignments
        if assignmentsChanged {
            if context.coordinator.suppressNextAssignmentRestyle {
                context.coordinator.suppressNextAssignmentRestyle = false
                context.coordinator.lastAssignments = paragraphAssignments
            } else {
                needsStyleRefresh = true
            }
        }
        let elementStylesChanged = context.coordinator.lastElementStyles
            != elementStyles
        if elementStylesChanged {
            context.coordinator.invalidateAttributeCache()
            needsStyleRefresh = true
        }
        if context.coordinator.lastFocusedScene != focusSceneIndex {
            context.coordinator.focus(scene: focusSceneIndex)
        }
        if context.coordinator.lastZoomScale != zoomScale {
            if let centeredTextView = textView as? ScreenplayPaperTextView {
                centeredTextView.zoomScale = zoomScale
            }
            context.coordinator.invalidateAttributeCache()
            needsStyleRefresh = true
        }
        if needsStyleRefresh {
            context.coordinator.applyStyles()
        }
        if receivedExternalText || assignmentsChanged || elementStylesChanged {
            context.coordinator.updateCurrentElement()
        }
        if receivedExternalText || context.coordinator.lastProposalFrame != proposalFrame {
            context.coordinator.updateProposalMarks()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: FountainTextEditor
        weak var textView: NSTextView?
        var isApplyingStyles = false
        private var needsRestyleAfterComposition = false
        var suppressNextAssignmentRestyle = false
        var isInsideRepresentableUpdate = false
        var isTidyingPaste = false
        var lastFocusedScene = -1
        var lastZoomScale = 1.0
        var lastAssignments: [ScreenplayParagraphElementAssignment] = []
        var renderingAssignments: [ScreenplayParagraphElementAssignment] = []
        var lastElementStyles: [ScreenplayElementStyleDefinition] = []
        var lastRepresentedText = ""
        var pendingEditedRange: NSRange?
        var pendingTextEdit: FountainTextEdit?
        var paragraphCache = FountainParagraphIndex()
        var fullParsePending = false
        var fullParseGeneration = 0
        var fullParseTask: Task<Void, Never>?
        var restyleTask: Task<Void, Never>?
        var restyleGeneration = 0
        var chunkRestylePending = false
        var preparedLookup: ScreenplayParagraphAssignmentReconciler.AssignmentLookup?
        private struct AssignmentLookupKey: Equatable {
            let assignments: [ScreenplayParagraphElementAssignment]
            let validStyleIDs: Set<String>
            let prefixWindow: Int
            let liveFingerprints: Set<String>
        }
        private var preparedLookupKey: AssignmentLookupKey?
        var textPublicationTask: Task<Void, Never>?
        var assignmentSyncTask: Task<Void, Never>?
        /// SmartType list or Elements chooser, whichever is open.
        private var picker: ScreenplayPickerPanel?
        private struct SmartTypeSession {
            let context: ScreenplaySmartType.Context
            /// The typed token in the document, replaced on accept.
            let tokenRange: NSRange
            let candidates: [String]
            let caret: Int
        }
        private var smartType: SmartTypeSession?
        private struct ElementChooserSession {
            let targetIndex: Int
            let styleIDs: [String]
            let selection: NSRange
        }
        private var elementChooser: ElementChooserSession?
        /// The highlighted row of whichever list is open.
        private var pickerHighlight = 0
        private var isAcceptingSmartType = false
        /// Tab and Return insert text themselves; that is not typing.
        private var isPerformingKeyCommand = false
        /// Names and locations elsewhere in the episode. Collected once per
        /// paragraph: typing inside one paragraph cannot change the others.
        private struct SmartTypeSources {
            let paragraphStart: Int
            let characters: [String]
            let locations: [String]
            let guessedCharacter: String?
            let prefersCJK: Bool
        }
        private var smartTypeSources: SmartTypeSources?
        private var lastPublishedStyle: ScreenplayElementStyleDefinition?
        var cachedParagraphs: [FountainParagraphSnapshot]?
        var attributeCache: [String: [NSAttributedString.Key: Any]] = [:]
        var activeLookup: ScreenplayParagraphAssignmentReconciler.AssignmentLookup?
        let screenplayUndoManager = UndoManager()
        var lastPublishedCursorContext: FountainCursorContext?
        var observedText = ""
        var isProgrammaticEdit = false
        var lastDocumentOptions: ScreenplayDocumentOptions?
        var lastProductionOptions: ScreenplayProductionOptions?
        var lastProposalFrame: ProposalEditingFrame?

        init(_ parent: FountainTextEditor) {
            self.parent = parent
            observedText = parent.text
            renderingAssignments = parent.paragraphAssignments
        }

        /// A generated/restored document is a new attributed document. Setting
        /// NSTextView.string inherits the first old paragraph's explicit style
        /// across the replacement and can turn an entire screenplay into headings.
        @discardableResult
        func replaceExternalText(_ value: String) -> Bool {
            guard let textView, let storage = textView.textStorage else { return true }
            cancelDeferredWork()
            dismissPicker()
            smartTypeSources = nil
            let selection = textView.selectedRange()
            isApplyingStyles = true
            let action = style(withID: builtInStyleID(for: .action))
                ?? parent.elementStyles.first
                ?? ScreenplayElementStyleDefinition.defaultStyles[0]
            let origin = (textView as? ScreenplayPaperTextView)?.scrollOrigin
            ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                storage.setAttributedString(NSAttributedString(string: value, attributes: attributes(for: action)))
            }
            textView.setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
            if let origin { (textView as? ScreenplayPaperTextView)?.restoreScrollOrigin(origin) }
            isApplyingStyles = false
            lastRepresentedText = value
            observedText = value
            (textView as? ScreenplayPaperTextView)?.invalidateContentCache()
            if paragraphCache.needsOffMainFullParse(text: value, edit: nil) {
                scheduleFullParseOffMain(value)
                return false
            }
            paragraphCache.replaceAll(value)
            return true
        }

        func handleElementShortcut(_ event: NSEvent) -> Bool {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            guard !key.isEmpty, !flags.isEmpty else { return false }
            guard let style = parent.elementStyles.first(where: { style in
                guard style.shortcutKey.lowercased() == key else { return false }
                var desired: NSEvent.ModifierFlags = []
                if style.shortcutUsesCommand { desired.insert(.command) }
                if style.shortcutUsesControl { desired.insert(.control) }
                if style.shortcutUsesOption { desired.insert(.option) }
                if style.shortcutUsesShift { desired.insert(.shift) }
                return desired == flags
            }) else { return false }
            applyElement(style.id)
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingStyles, let textView else { return }
            // Intermediate IME buffers belong to NSTextInputClient. Restyling
            // restores the selection, which can otherwise terminate a marked
            // range. Wait for committed text before parsing/publishing it.
            if textView.hasMarkedText() {
                cancelDeferredWork()
                dismissPicker()
                return
            }
            // The typewriter moves the typing spot only for the author's typing,
            // and after this edit has been restyled. Undo, redo and programmatic
            // edits leave the view where it is.
            let typed = !isProgrammaticEdit && !screenplayUndoManager.isUndoing && !screenplayUndoManager.isRedoing
            defer { if typed { keepTypingSpotForTypewriter() } }
            let oldText = observedText
            let currentText = textView.string
            if oldText != currentText, !textView.hasMarkedText() {
                observedText = currentText
                parent.studioSession?.didEdit(oldText: oldText, newText: currentText,
                                             userInitiated: !isProgrammaticEdit && !screenplayUndoManager.isUndoing && !screenplayUndoManager.isRedoing)
            }
            (textView as? ScreenplayPaperTextView)?.invalidateContentCache()
            if parent.proposalFrame != nil { updateProposalMarks() }
            let edit = pendingTextEdit
            pendingTextEdit = nil
            let namesChanged = adoptKnownCharacterNames()
            let keystroke = edit.map(FountainParagraphIndex.isKeystroke) ?? false
            if fullParsePending && keystroke && !namesChanged {
                dismissPicker()
                scheduleTextPublication(textView.string)
                updateCurrentElement()
                return
            }
            if namesChanged || paragraphCache.needsOffMainFullParse(text: currentText, edit: edit) {
                if (currentText as NSString).length >= FountainParagraphIndex.fullParseUTF16Threshold {
                    dismissPicker()
                    scheduleFullParseOffMain(currentText)
                    if !keystroke { applyProvisionalVisibleStyle() }
                    scheduleTextPublication(textView.string)
                    updateCurrentElement()
                    return
                }
            }
            let dirty: NSRange
            if namesChanged {
                paragraphCache.replaceAll(currentText)
                dirty = NSRange(location: 0, length: (currentText as NSString).length)
            } else {
                dirty = paragraphCache.integrate(text: currentText, edit: edit)
            }
            if needsRestyleAfterComposition {
                needsRestyleAfterComposition = false
                applyStyles()
            } else if (currentText as NSString).length >= 2_000 && dirty.length >= 2_000 {
                beginLargeRestyle()
            } else {
                applyStyles(in: dirty.length == 0 ? affectedParagraphRange() : dirty)
                if chunkRestylePending { beginLargeRestyle() }
            }
            scheduleTextPublication(textView.string)
            scheduleAssignmentSynchronization()
            updateCurrentElement()
            if !keystroke { smartTypeSources = nil }
            if isAcceptingSmartType || isPerformingKeyCommand {
                // The key or accept path decides what opens next.
            } else if keystroke, !isProgrammaticEdit, !screenplayUndoManager.isUndoing,
                      !screenplayUndoManager.isRedoing {
                refreshSmartType()
            } else {
                dismissPicker()
            }
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            screenplayUndoManager
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isApplyingStyles, let textView, !textView.hasMarkedText() else { return }
            updateCurrentElement()
            // Typing moves the caret too; textDidChange refreshes the list then.
            guard pendingTextEdit == nil, !isAcceptingSmartType else { return }
            let selection = textView.selectedRange()
            if let smartType, selection != NSRange(location: smartType.caret, length: 0) {
                dismissPicker()
            } else if let elementChooser, selection != elementChooser.selection {
                dismissPicker()
            }
        }

        func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            let beforeNSString = textView.string as NSString
            let safeLocation = min(max(affectedCharRange.location, 0), beforeNSString.length)
            let safeLength = min(
                max(affectedCharRange.length, 0),
                max(beforeNSString.length - safeLocation, 0)
            )
            let safeRange = NSRange(location: safeLocation, length: safeLength)
            if let frame = parent.proposalFrame, !frame.allows(safeRange, length: beforeNSString.length) {
                refuseProposalEdit()
                return false
            }
            if !isTidyingPaste, !isProgrammaticEdit,
               let replacementString,
               replacementString.contains(where: { $0.isNewline }),
               let tidied = ScriptFormatEngine.tidyPastedScreenplay(
                    replacementString,
                    precedingCharacterName: precedingCharacterName(before: safeRange.location)
               ) {
                let range = safeRange
                DispatchQueue.main.async { [weak self, weak textView] in
                    guard let self, let textView else { return }
                    self.isTidyingPaste = true
                    textView.insertText(tidied, replacementRange: range)
                    self.isTidyingPaste = false
                }
                return false
            }
            let replacementLength = ((replacementString ?? "") as NSString).length
            pendingEditedRange = NSRange(
                location: safeRange.location,
                length: max(replacementLength, 1)
            )
            pendingTextEdit = FountainTextEdit(
                location: safeRange.location,
                oldLength: safeLength,
                newLength: replacementLength
            )
            return true
        }

        func textView(
            _ textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if handlePickerCommand(commandSelector) { return true }
            // Esc: Final Draft has no completion popup. Never open AppKit's.
            if commandSelector == #selector(NSResponder.cancelOperation(_:))
                || commandSelector == #selector(NSTextView.complete(_:)) {
                return true
            }
            guard let paragraph = currentParagraph() else { return false }
            switch commandSelector {
            case #selector(NSResponder.insertTab(_:)):
                return handleTab(in: paragraph, textView: textView)
            case #selector(NSResponder.insertBacktab(_:)):
                return cycleElement(from: paragraph, direction: .backward, textView: textView)
            case #selector(NSResponder.insertNewline(_:)):
                return handleReturn(in: paragraph, textView: textView)
            default:
                return false
            }
        }

        /// Up, Down, Tab, Return and Esc belong to an open list.
        private func handlePickerCommand(_ selector: Selector) -> Bool {
            if let elementChooser {
                switch selector {
                case #selector(NSResponder.moveUp(_:)): movePickerHighlight(by: -1)
                case #selector(NSResponder.moveDown(_:)): movePickerHighlight(by: 1)
                case #selector(NSResponder.insertNewline(_:)):
                    pickElement(at: pickerHighlight, in: elementChooser)
                case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
                    dismissPicker()
                case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
                    break
                default:
                    dismissPicker()
                    return false
                }
                return true
            }
            guard let smartType else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                movePickerHighlight(by: -1)
            case #selector(NSResponder.moveDown(_:)):
                movePickerHighlight(by: 1)
            case #selector(NSResponder.insertTab(_:)):
                acceptSmartType(viaTab: true)
            case #selector(NSResponder.insertNewline(_:)):
                // Nothing typed yet: Return does what it does without a list.
                guard !smartType.context.typed.isEmpty else {
                    dismissPicker()
                    return false
                }
                acceptSmartType(viaTab: false)
                if let textView, let paragraph = currentParagraph() {
                    _ = handleReturn(in: paragraph, textView: textView)
                }
            case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
                dismissPicker()
            default:
                return false
            }
            return true
        }

        /// Where the caret is, in the terms of Final Draft's Tab and Return.
        private func keyFlowPosition(
            _ paragraph: FountainParagraphSnapshot,
            style: ScreenplayElementStyleDefinition,
            caret: Int
        ) -> ScreenplayKeyFlow.Position {
            let contentEnd = paragraphContentEnd(paragraph)
            var atEnd = caret >= contentEnd
            if !atEnd, style.baseType == .parenthetical, caret == contentEnd - 1,
               let textView, ")）".contains((textView.string as NSString).substring(with: NSRange(location: caret, length: 1))) {
                atEnd = true
            }
            let trimmed = paragraph.trimmedText
            var baseType = style.baseType
            // A blank line nobody chose an element for is Final Draft's
            // default element, Action.
            if trimmed.isEmpty, paragraph.inferredType == .general,
               explicitStyleID(for: paragraph) == nil {
                baseType = .action
            }
            return ScreenplayKeyFlow.Position(
                baseType: baseType,
                isEmpty: trimmed.isEmpty,
                isEmptyParenthetical: trimmed == "()" || trimmed == "（）",
                atEnd: atEnd
            )
        }

        private func paragraphContentEnd(_ paragraph: FountainParagraphSnapshot) -> Int {
            NSMaxRange(paragraph.utf16Range) - trailingLineBreakLength(in: paragraph.rawText)
        }

        private func handleTab(in paragraph: FountainParagraphSnapshot, textView: NSTextView) -> Bool {
            guard textView.selectedRange().length == 0 else {
                return cycleElement(from: paragraph, direction: .forward, textView: textView)
            }
            let current = styleForParagraph(paragraph)
            let position = keyFlowPosition(paragraph, style: current, caret: textView.selectedRange().location)
            if lastDocumentOptions?.smartTypeTabToExtension == true,
               position.baseType == .character, !position.isEmpty, position.atEnd {
                textView.insertText(ScreenplaySmartType.containsCJK(paragraph.trimmedText) ? "（" : " (",
                                    replacementRange: textView.selectedRange())
                return true
            }
            switch ScreenplayKeyFlow.tab(position) {
            case .nothing:
                break
            case .cycle:
                return cycleElement(from: paragraph, direction: .forward, textView: textView)
            case .newParagraph(let type):
                newParagraph(builtInStyleID(for: type), after: paragraph, in: textView)
            case .newParenthetical:
                newParagraph(ScreenplayElementStyleID.parenthetical, after: paragraph, in: textView,
                             contents: parentheticalBrackets(near: paragraph), caretOffset: 1)
            case .change(let type):
                applyElement(builtInStyleID(for: type), to: paragraph)
            case .changeToParenthetical:
                replaceContents(of: paragraph, with: parentheticalBrackets(near: paragraph), caretOffset: 1,
                                styleID: ScreenplayElementStyleID.parenthetical, in: textView)
            case .leaveParenthetical:
                replaceContents(of: paragraph, with: "", caretOffset: 0,
                                styleID: ScreenplayElementStyleID.dialogue, in: textView)
            }
            return true
        }

        private func handleReturn(in paragraph: FountainParagraphSnapshot, textView: NSTextView) -> Bool {
            guard textView.selectedRange().length == 0 else { return false }
            let current = styleForParagraph(paragraph)
            let position = keyFlowPosition(paragraph, style: current, caret: textView.selectedRange().location)
            switch ScreenplayKeyFlow.returnKey(position) {
            case .chooser:
                showElementMenu()
            case .leaveParenthetical:
                replaceContents(of: paragraph, with: "", caretOffset: 0,
                                styleID: ScreenplayElementStyleID.dialogue, in: textView)
            case .nextElement:
                let next = style(withID: current.nextStyleID)?.id ?? builtInStyleID(for: .action)
                newParagraph(next, after: paragraph, in: textView)
            case .split:
                split(paragraph, keeping: current, in: textView)
            }
            return true
        }

        /// Chinese cues get full-width brackets, as the parser writes them.
        private func parentheticalBrackets(near paragraph: FountainParagraphSnapshot) -> String {
            let text = paragraph.trimmedText.isEmpty
                ? (precedingCharacterName(before: paragraph.utf16Range.location) ?? "")
                : paragraph.trimmedText
            let cjk = text.isEmpty
                ? ScreenplaySmartType.containsCJK(String((textView?.string ?? "").prefix(4_000)))
                : ScreenplaySmartType.containsCJK(text)
            return cjk ? "（）" : "()"
        }

        /// A new paragraph of `styleID` after `paragraph`, as one undo step.
        private func newParagraph(
            _ styleID: String,
            after paragraph: FountainParagraphSnapshot,
            in textView: NSTextView,
            contents: String = "",
            caretOffset: Int? = nil
        ) {
            guard style(withID: styleID) != nil else { return }
            dismissPicker()
            let contentEnd = paragraphContentEnd(paragraph)
            let targetIndex = paragraph.index + 1
            let previousAssignments = parent.paragraphAssignments
            var shifted = previousAssignments
            var didShift = false
            for index in shifted.indices where shifted[index].paragraphIndex >= targetIndex {
                shifted[index].paragraphIndex += 1
                didShift = true
            }
            let undoManager = screenplayUndoManager
            textView.breakUndoCoalescing()
            undoManager.beginUndoGrouping()
            if didShift {
                shifted.sort { $0.paragraphIndex < $1.paragraphIndex }
                lastAssignments = shifted
                parent.paragraphAssignments = shifted
            }
            // The index follows the edit in textDidChange. Dropping it here
            // made every Return reparse the whole episode.
            isPerformingKeyCommand = true
            textView.insertText("\n" + contents, replacementRange: NSRange(location: contentEnd, length: 0))
            isPerformingKeyCommand = false
            // The caret may have sat before a closing bracket; it goes into
            // the new paragraph either way.
            let offset = caretOffset ?? (contents as NSString).length
            textView.setSelectedRange(NSRange(location: contentEnd + 1 + offset, length: 0))
            applyElement(styleID, paragraphIndex: targetIndex)
            undoManager.registerUndo(withTarget: self) { coordinator in
                coordinator.restoreAssignments(previousAssignments)
            }
            undoManager.setActionName("插入剧本元素")
            undoManager.endUndoGrouping()
            textView.breakUndoCoalescing()
        }

        /// Return in the middle of a paragraph: both halves keep the element.
        private func split(
            _ paragraph: FountainParagraphSnapshot,
            keeping current: ScreenplayElementStyleDefinition,
            in textView: NSTextView
        ) {
            dismissPicker()
            let targetIndex = paragraph.index + 1
            let previousAssignments = parent.paragraphAssignments
            var shifted = previousAssignments
            for index in shifted.indices where shifted[index].paragraphIndex >= targetIndex {
                shifted[index].paragraphIndex += 1
            }
            let undoManager = screenplayUndoManager
            textView.breakUndoCoalescing()
            undoManager.beginUndoGrouping()
            if shifted != previousAssignments {
                shifted.sort { $0.paragraphIndex < $1.paragraphIndex }
                lastAssignments = shifted
                parent.paragraphAssignments = shifted
            }
            isPerformingKeyCommand = true
            textView.insertText("\n", replacementRange: textView.selectedRange())
            isPerformingKeyCommand = false
            if let first = paragraphCache.snapshots.first(where: { $0.index == paragraph.index }) {
                applyElement(current.id, to: first)
            }
            if let second = currentParagraph() {
                applyElement(current.id, to: second)
            }
            undoManager.registerUndo(withTarget: self) { coordinator in
                coordinator.restoreAssignments(previousAssignments)
            }
            undoManager.setActionName("拆分段落")
            undoManager.endUndoGrouping()
            textView.breakUndoCoalescing()
        }

        /// An empty paragraph changes in place: "()" in, or "()" out.
        private func replaceContents(
            of paragraph: FountainParagraphSnapshot,
            with contents: String,
            caretOffset: Int,
            styleID: String,
            in textView: NSTextView
        ) {
            guard style(withID: styleID) != nil else { return }
            dismissPicker()
            let range = NSRange(location: paragraph.utf16Range.location,
                                length: paragraphContentEnd(paragraph) - paragraph.utf16Range.location)
            let previousAssignments = parent.paragraphAssignments
            let undoManager = screenplayUndoManager
            textView.breakUndoCoalescing()
            undoManager.beginUndoGrouping()
            if range.length > 0 || !contents.isEmpty {
                isPerformingKeyCommand = true
                textView.insertText(contents, replacementRange: range)
                isPerformingKeyCommand = false
            }
            textView.setSelectedRange(NSRange(location: range.location + caretOffset, length: 0))
            applyElement(styleID, paragraphIndex: paragraph.index)
            undoManager.registerUndo(withTarget: self) { coordinator in
                coordinator.restoreAssignments(previousAssignments)
            }
            undoManager.setActionName("更改剧本元素")
            undoManager.endUndoGrouping()
            textView.breakUndoCoalescing()
        }

        private struct EditorCommandSnapshot {
            let documentID: UUID?
            let content: NSAttributedString
            let assignments: [ScreenplayParagraphElementAssignment]
            let selection: NSRange
            let documentOptionsData: Data?
            let productionOptionsData: Data?
            let sceneRecordsData: Data?
            let activeRevisionID: UUID?
            let adoptedScenesData: Data?
        }

        private func commandSnapshot(in textView: NSTextView) -> EditorCommandSnapshot {
            EditorCommandSnapshot(
                documentID: parent.studioSession?.workspace.projectID,
                content: NSAttributedString(attributedString: textView.textStorage ?? NSTextStorage()),
                assignments: parent.paragraphAssignments,
                selection: textView.selectedRange(),
                documentOptionsData: parent.studioSession?.workspace.documentOptionsData,
                productionOptionsData: parent.studioSession?.workspace.productionOptionsData,
                sceneRecordsData: parent.studioSession?.workspace.sceneRecordsData,
                activeRevisionID: parent.studioSession?.project.currentEpisode?.activeRevisionID,
                adoptedScenesData: parent.studioSession?.project.currentEpisode?.adoptedScenesData
            )
        }

        /// A menu insertion is one author action. Store one reversible editor
        /// snapshot so NSTextView's typing coalescing and model autosave cannot
        /// split the text change from its explicit paragraph assignment.
        func insertElement(_ styleID: String) {
            guard let textView, let storage = textView.textStorage,
                  let targetStyle = style(withID: styleID), textView.isEditable else { return }
            let selection = textView.selectedRange()
            let end = min(NSMaxRange(selection), storage.length)
            let paragraphs = paragraphSnapshots()
            guard let paragraph = paragraphs.first(where: {
                end >= $0.utf16Range.location && end < NSMaxRange($0.utf16Range)
            }) ?? paragraphs.last(where: { end >= $0.utf16Range.location }) else { return }

            cancelDeferredWork()
            textView.breakUndoCoalescing()
            let before = commandSnapshot(in: textView)
            let insertionLocation = NSMaxRange(paragraph.utf16Range)
            let insertionRange = NSRange(location: insertionLocation, length: 0)
            let targetIndex = paragraph.index + 1
            let undoManager = screenplayUndoManager
            undoManager.disableUndoRegistration()
            guard textView.shouldChangeText(in: insertionRange, replacementString: "\n") else {
                undoManager.enableUndoRegistration()
                return
            }
            var assignments = before.assignments
            for index in assignments.indices where assignments[index].paragraphIndex >= targetIndex {
                assignments[index].paragraphIndex += 1
            }
            assignments.append(ScreenplayParagraphElementAssignment(
                paragraphIndex: targetIndex,
                elementStyleID: targetStyle.id,
                textFingerprint: ""
            ))
            assignments.sort { $0.paragraphIndex < $1.paragraphIndex }
            parent.paragraphAssignments = assignments
            lastAssignments = assignments
            ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                storage.replaceCharacters(in: insertionRange, with: "\n")
            }
            invalidateParagraphCache()
            let caretLocation = insertionLocation == before.content.length
                ? insertionLocation + 1 : insertionLocation
            textView.setSelectedRange(NSRange(location: caretLocation, length: 0))
            applyStyles()
            textView.didChangeText()
            publishTextIfNeeded()
            updateCurrentElement()
            undoManager.enableUndoRegistration()
            undoManager.registerUndo(withTarget: self) { coordinator in
                coordinator.restoreCommandSnapshot(before)
            }
            undoManager.setActionName("插入剧本元素")
            textView.window?.makeFirstResponder(textView)
        }

        @discardableResult
        func replaceRange(_ range: NSRange, with replacement: String, recordsUndo: Bool = true) -> Bool {
            guard let textView, let storage = textView.textStorage, textView.isEditable,
                  textView.textLayoutManager != nil else { return false }
            let start = min(max(0, range.location), storage.length)
            let safe = NSRange(location: start, length: min(max(0, range.length), storage.length - start))
            cancelDeferredWork()
            textView.breakUndoCoalescing()
            let before = commandSnapshot(in: textView)
            isProgrammaticEdit = true
            defer { isProgrammaticEdit = false }
            screenplayUndoManager.disableUndoRegistration()
            guard textView.shouldChangeText(in: safe, replacementString: replacement) else {
                screenplayUndoManager.enableUndoRegistration()
                return false
            }
            do {
                ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                    storage.replaceCharacters(in: safe, with: replacement)
                }
                invalidateParagraphCache()
                synchronizeAssignmentsFromTextStorage()
                textView.setSelectedRange(NSRange(location: start + (replacement as NSString).length, length: 0))
                applyStyles()
                textView.didChangeText()
                publishTextIfNeeded()
                updateCurrentElement()
            }
            screenplayUndoManager.enableUndoRegistration()
            if recordsUndo {
                screenplayUndoManager.registerUndo(withTarget: self) { $0.restoreCommandSnapshot(before) }
                screenplayUndoManager.setActionName("编辑剧本")
            }
            return true
        }

        func replaceCreativeRange(_ range: NSRange, with replacement: String, actionName: String,
                                  elementChoices: [ProposalElementChoice] = [],
                                  commit: () throws -> Void) throws {
            guard let textView else { throw WorkbenchError.message("当前剧本不可编辑。") }
            let before = commandSnapshot(in: textView)
            guard replaceRange(range, with: replacement, recordsUndo: false) else {
                throw WorkbenchError.message("未能采用试稿，原稿未更改。")
            }
            // Element choices the author made on the trial paper belong to the
            // same act. They join the one undo step registered below.
            if !elementChoices.isEmpty {
                screenplayUndoManager.disableUndoRegistration()
                invalidateParagraphCache()
                let paragraphs = paragraphSnapshots()
                for choice in elementChoices {
                    let location = range.location + choice.offset
                    if let paragraph = paragraphs.first(where: { $0.utf16Range.location == location }) {
                        applyElement(choice.elementStyleID, to: paragraph)
                    }
                }
                screenplayUndoManager.enableUndoRegistration()
            }
            do {
                try commit()
            } catch {
                // restoreCommandSnapshot normally registers the inverse for
                // redo. Suppress it here: the failed transaction was never an
                // author action and must leave no entry in either stack.
                let previousProgrammaticEdit = isProgrammaticEdit
                isProgrammaticEdit = true
                screenplayUndoManager.disableUndoRegistration()
                restoreCommandSnapshot(before)
                screenplayUndoManager.enableUndoRegistration()
                isProgrammaticEdit = previousProgrammaticEdit
                throw error
            }
            screenplayUndoManager.beginUndoGrouping()
            screenplayUndoManager.registerUndo(withTarget: self) { $0.restoreCommandSnapshot(before) }
            screenplayUndoManager.setActionName(actionName)
            screenplayUndoManager.endUndoGrouping()
        }

        @discardableResult
        func configureStudio() -> Bool {
            guard let paper = textView as? ScreenplayPaperTextView else { return false }
            let document = parent.documentOptionsOverride ?? parent.studioSession?.documentOptions ?? ScreenplayDocumentOptions()
            let production = parent.productionOptionsOverride ?? parent.studioSession?.productionOptions ?? .standard
            let changed = layoutOptions(lastDocumentOptions) != layoutOptions(document)
                || lastProductionOptions != production
            paper.documentTitle = parent.documentTitleOverride ?? parent.studioSession?.project.title ?? ""
            paper.sceneIDs = parent.sceneIDsOverride ?? parent.studioSession?.workspace.sceneRecords.sorted { $0.order < $1.order }.map { $0.id.uuidString } ?? []
            lastDocumentOptions = document
            guard changed else { return false }
            lastProductionOptions = production
            paper.documentOptions = document
            paper.showsDocumentInvisibles = parent.showsInvisibleCharacters
            paper.productionOptions = production
            paper.documentTitle = parent.documentTitleOverride ?? parent.studioSession?.project.title ?? ""
            paper.sceneIDs = parent.sceneIDsOverride ?? parent.studioSession?.workspace.sceneRecords.sorted { $0.order < $1.order }.map { $0.id.uuidString } ?? []
            paper.geometry = ScreenplayPageGeometry(options: document)
            (paper.textContainer as? ScreenplayPageTextContainer)?.lockedAnchors = production.lockedPages.map(\.anchorOffset).sorted()
            paper.isAutomaticQuoteSubstitutionEnabled = document.smartQuotes
            invalidateAttributeCache()
            ScreenplayTextLayoutGeometry.invalidateLayout(in: paper)
            paper.invalidatePagination()
            paper.needsLayout = true
            paper.needsDisplay = true
            return true
        }

        private func layoutOptions(_ options: ScreenplayDocumentOptions?) -> ScreenplayDocumentOptions? {
            guard var copy = options else { return nil }
            copy.smartTypeEntries = [:]
            copy.bookmarks = []
            copy.macros = []
            return copy
        }

        private func applyProductionAttributes(to storage: NSTextStorage) {
            guard let production = lastProductionOptions else { return }
            for mark in production.revisionMarks where ScreenplayRevisionRendering.isVisible(mark, options: production) {
                guard let set = production.revisionSets.first(where: { $0.id == mark.revisionSetID }) else { continue }
                let start = min(max(0, mark.range.location), storage.length)
                let range = NSRange(location: start, length: min(mark.range.length, storage.length - start))
                guard range.length > 0 else { continue }
                storage.addAttribute(.foregroundColor, value: NSColor(studioHex: set.textColorHex) ?? NSColor.textColor, range: range)
                if set.underline { storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                if set.strikeThrough { storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                if set.bold { storage.addAttribute(.strokeWidth, value: -0.6, range: range) }
            }
            // 文字颜色与高亮色：作者在正文里选中后设定，按范围记录。
            for mark in production.colorMarks {
                let start = min(max(0, mark.range.location), storage.length)
                let range = NSRange(location: start, length: min(mark.range.length, storage.length - start))
                guard range.length > 0 else { continue }
                if let hex = mark.textColorHex, let color = NSColor(studioHex: hex) {
                    storage.addAttribute(.foregroundColor, value: color, range: range)
                }
                if let hex = mark.highlightHex, let color = NSColor(studioHex: hex) {
                    storage.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.45), range: range)
                }
            }
            // 人物高亮：人物行（按元素样式认出）的名字在指定人物列表里时，整行加底色。
            let highlighted = Set(lastDocumentOptions?.highlightedCharacters ?? [])
            if !highlighted.isEmpty {
                let value = storage.string as NSString
                var cueLines: [NSRange] = []
                storage.enumerateAttribute(.screenplayElementStyleID, in: NSRange(location: 0, length: storage.length)) { styleID, range, _ in
                    guard (styleID as? String) == ScreenplayElementStyleID.character else { return }
                    let line = value.paragraphRange(for: NSRange(location: range.location, length: 0))
                    let name = ScreenplayCueName.name(from: value.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines))
                    if highlighted.contains(name) { cueLines.append(line) }
                }
                for line in cueLines {
                    storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), range: line)
                }
            }
            if production.tagsMode {
                for tag in production.tags {
                    guard let source = tag.range, source.location >= 0, source.location < storage.length,
                          let category = production.tagCategories.first(where: { $0.id == tag.categoryID }) else { continue }
                    let range = NSRange(location: source.location, length: min(source.length, storage.length - source.location))
                    storage.addAttribute(.backgroundColor, value: (NSColor(studioHex: category.colorHex) ?? .systemOrange).withAlphaComponent(0.22), range: range)
                    storage.addAttribute(.toolTip, value: category.name + ": " + tag.name, range: range)
                }
            }
        }

        /// Wires the paper's key, focus and typing hooks to this coordinator.
        func attach(to paper: ScreenplayPaperTextView) {
            paper.elementMenuProvider = { [weak self] in self?.makeElementMenu() }
            paper.elementShortcutHandler = { [weak self] event in self?.handleElementShortcut(event) ?? false }
            paper.productionMenuProvider = { nil }
            paper.insertionPointDidMove = { [weak self] in self?.updateCurrentElement() }
            paper.exitFocusHandler = { [weak self] in
                guard let exit = self?.parent.onExitFocusMode else { return false }
                return exit()
            }
            paper.pickerKeyHandler = { [weak self] event in self?.handleChooserKey(event) ?? false }
            paper.capitalizesTypedLetter = { [weak self] in self?.capitalizesTypedLetter() ?? false }
            paper.modifierFlagsDidChange = { [weak self] flags in self?.modifierFlagsDidChange(flags) }
            // Pinyin being composed: the input method's candidates own the
            // keys and the space under the caret.
            paper.markedTextDidChange = { [weak self, weak paper] in
                if paper?.hasMarkedText() == true { self?.dismissPicker() }
            }
            paper.focusDidLeave = { [weak self] in
                self?.dismissPicker()
                self?.parent.controller.setHeldModifierHint(nil)
            }
            if let clip = paper.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                scrollObserver.map(NotificationCenter.default.removeObserver)
                scrollObserver = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.followCaretWithPicker() }
                }
            }
        }

        private var scrollObserver: NSObjectProtocol?

        /// The list follows the caret when the paper scrolls, and closes
        /// when the caret line leaves the view.
        private func followCaretWithPicker() {
            guard let picker, picker.isVisible, let textView, let window = textView.window else { return }
            let caret = min(textView.selectedRange().location, (textView.string as NSString).length)
            let rect = textView.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
            let visible = window.convertToScreen(textView.convert(textView.visibleRect, to: nil))
            guard rect != .zero, visible.intersects(rect.insetBy(dx: -1, dy: -1)) else {
                dismissPicker()
                return
            }
            picker.place(below: rect, screen: window.screen)
        }

        // MARK: SmartType

        var smartTypeSuggestions: [String] { smartType?.candidates ?? [] }
        var highlightedSmartTypeSuggestion: String? {
            guard let smartType, smartType.candidates.indices.contains(pickerHighlight) else { return nil }
            return smartType.candidates[pickerHighlight]
        }
        var isChoosingElement: Bool { elementChooser != nil }

        /// Final Draft opens SmartType while you type in a cue, a heading or a
        /// transition, and after a heading list hands over to the next one;
        /// not when Tab or a click lands on a line.
        private func refreshSmartType(requiring kind: ScreenplaySmartType.Kind? = nil) {
            elementChooser = nil
            guard let textView, lastDocumentOptions?.smartTypeEnabled != false,
                  !textView.hasMarkedText(), textView.selectedRange().length == 0,
                  let paragraph = currentParagraph() else {
                dismissPicker()
                return
            }
            let caret = textView.selectedRange().location
            let start = paragraph.utf16Range.location
            // Suggestions complete the end of the line only.
            guard caret >= start, caret >= paragraphContentEnd(paragraph) else {
                dismissPicker()
                return
            }
            let line = (textView.string as NSString).substring(with: NSRange(location: start, length: caret - start))
            let base = lastPublishedStyle?.baseType ?? styleForParagraph(paragraph).baseType
            guard let context = ScreenplaySmartType.context(baseType: base, line: line),
                  kind == nil || context.kind == kind else {
                dismissPicker()
                return
            }
            let candidates = ScreenplaySmartType.candidates(
                for: context, lists: smartTypeLists(for: context.kind, in: paragraph))
            guard !candidates.isEmpty else {
                dismissPicker()
                return
            }
            smartType = SmartTypeSession(
                context: context,
                tokenRange: NSRange(location: start + context.tokenStart, length: caret - start - context.tokenStart),
                candidates: candidates,
                caret: caret
            )
            showPicker(title: "智能输入", rows: candidates.map { .init(key: nil, title: $0) }, highlighted: 0)
            updateSmartTypeGhost()
            publishHint()
        }

        private func smartTypeLists(
            for kind: ScreenplaySmartType.Kind,
            in paragraph: FountainParagraphSnapshot
        ) -> ScreenplaySmartType.Lists {
            let sources = smartTypeSources(for: paragraph)
            let entries = lastDocumentOptions?.smartTypeEntries ?? [:]
            var lists = ScreenplaySmartType.Lists()
            lists.alphabetical = lastDocumentOptions?.smartTypeAlphabetical ?? true
            lists.prefersCJK = sources.prefersCJK
            switch kind {
            case .character:
                lists.characters = sources.characters + ScreenplaySmartType.cleanedStoredNames(
                    entries["characters"] ?? [], documentNames: sources.characters)
                if lastDocumentOptions?.smartTypeGuessNextCharacter == true {
                    lists.preferredCharacter = sources.guessedCharacter
                }
            case .location:
                lists.locations = sources.locations + (entries["locations"] ?? [])
            case .characterExtension:
                lists.extensions = entries["extensions"] ?? []
            case .sceneIntro:
                lists.intros = entries["intExt"] ?? []
            case .timeOfDay:
                lists.times = entries["times"] ?? []
            case .transition:
                lists.transitions = entries["transitions"] ?? []
            }
            return lists
        }

        /// Cue names and heading locations painted elsewhere in the episode.
        /// One pass over the style runs, not a parse per paragraph.
        private func smartTypeSources(for paragraph: FountainParagraphSnapshot) -> SmartTypeSources {
            if let cached = smartTypeSources, cached.paragraphStart == paragraph.utf16Range.location {
                return cached
            }
            var names: [String] = []
            var locations: [String] = []
            var cues: [(location: Int, name: String)] = []
            var lastHeading = -1
            let storage = textView?.textStorage
            let string = (storage?.string ?? "") as NSString
            let types = Dictionary(parent.elementStyles.map { ($0.id, $0.baseType) }, uniquingKeysWith: { first, _ in first })
            if let storage, storage.length > 0 {
                storage.enumerateAttribute(.screenplayElementStyleID,
                                           in: NSRange(location: 0, length: storage.length)) { value, run, _ in
                    guard let id = value as? String, let type = types[id],
                          type == .character || type == .dualDialogue || type == .sceneHeading else { return }
                    var location = run.location
                    while location < NSMaxRange(run) {
                        let line = string.lineRange(for: NSRange(location: location, length: 0))
                        defer { location = max(NSMaxRange(line), location + 1) }
                        guard line.location != paragraph.utf16Range.location else { continue }
                        let text = string.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }
                        if type == .sceneHeading {
                            if line.location < paragraph.utf16Range.location { lastHeading = line.location }
                            if let place = ScreenplaySmartType.location(inHeading: text) { locations.append(place) }
                        } else {
                            let name = FountainParser.strippedCharacterCueName(text)
                            guard !name.isEmpty else { continue }
                            names.append(name)
                            if line.location < paragraph.utf16Range.location { cues.append((line.location, name)) }
                        }
                    }
                }
            }
            // Final Draft's guess: the speaker before the last one in this scene.
            let sceneCues = cues.filter { $0.location > lastHeading }.map(\.name)
            let guessed = sceneCues.last.flatMap { last in sceneCues.reversed().first { $0 != last } }
            let sources = SmartTypeSources(
                paragraphStart: paragraph.utf16Range.location,
                characters: names,
                locations: locations,
                guessedCharacter: guessed,
                prefersCJK: ScreenplaySmartType.containsCJK(string.substring(to: min(string.length, 4_000)))
            )
            smartTypeSources = sources
            return sources
        }

        private func updateSmartTypeGhost() {
            guard let paper = textView as? ScreenplayPaperTextView else { return }
            guard let smartType, let candidate = highlightedSmartTypeSuggestion else {
                paper.ghostSuffix = ""
                return
            }
            paper.ghostSuffix = ScreenplaySmartType.ghost(for: candidate, typed: smartType.context.typed)
        }

        /// Tab takes the suggestion and stays; Return takes it and goes on
        /// (the caller inserts the next element). A heading hands over from
        /// intro to location to time of day.
        private func acceptSmartType(viaTab: Bool) {
            guard let smartType, let candidate = highlightedSmartTypeSuggestion, let textView else {
                dismissPicker()
                return
            }
            let kind = smartType.context.kind
            let text = ScreenplaySmartType.insertion(for: candidate, kind: kind, viaTab: viaTab)
            dismissPicker()
            // Its own undo step, apart from the letters typed before it.
            textView.breakUndoCoalescing()
            screenplayUndoManager.beginUndoGrouping()
            isAcceptingSmartType = true
            if let paper = textView as? ScreenplayPaperTextView {
                paper.insertCompletion(text, replacing: smartType.tokenRange)
            } else {
                textView.insertText(text, replacementRange: smartType.tokenRange)
            }
            isAcceptingSmartType = false
            screenplayUndoManager.setActionName("智能输入")
            screenplayUndoManager.endUndoGrouping()
            textView.breakUndoCoalescing()
            if let next = ScreenplaySmartType.chainedKind(after: kind, viaTab: viaTab) {
                refreshSmartType(requiring: next)
            }
            publishHint()
        }

        // MARK: Lists and the Elements chooser

        private func showPicker(title: String, rows: [ScreenplayPickerPanel.Row], highlighted: Int) {
            pickerHighlight = highlighted
            guard let textView, let window = textView.window else { return }
            let panel = picker ?? ScreenplayPickerPanel()
            picker = panel
            panel.onPick = { [weak self] row in self?.pickerDidPick(row) }
            let caret = min(textView.selectedRange().location, (textView.string as NSString).length)
            var rect = textView.firstRect(forCharacterRange: NSRange(location: caret, length: 0), actualRange: nil)
            if rect.origin == .zero, rect.height < 1 {
                let local = textView.convert(textView.visibleRect, to: nil)
                rect = window.convertToScreen(NSRect(x: local.minX + 72, y: local.midY, width: 1, height: 16))
            }
            panel.show(title: title, rows: rows, highlighted: highlighted, below: rect, parent: window)
        }

        func dismissPicker() {
            let wasOpen = smartType != nil || elementChooser != nil
            smartType = nil
            elementChooser = nil
            picker?.dismiss()
            if let paper = textView as? ScreenplayPaperTextView, !paper.ghostSuffix.isEmpty {
                paper.ghostSuffix = ""
            }
            if wasOpen { publishHint() }
        }

        private func pickerDidPick(_ row: Int) {
            if let elementChooser {
                pickElement(at: row, in: elementChooser)
            } else if smartType != nil {
                pickerHighlight = row
                acceptSmartType(viaTab: true)
            }
        }

        private func movePickerHighlight(by delta: Int) {
            let count = smartType?.candidates.count ?? elementChooser?.styleIDs.count ?? 0
            guard count > 0 else { return }
            pickerHighlight = min(max(0, pickerHighlight + delta), count - 1)
            picker?.moveHighlight(by: pickerHighlight - (picker?.highlighted ?? 0))
            updateSmartTypeGhost()
        }

        /// Final Draft's letters in the Elements chooser.
        private static let chooserKeys: [String: String] = [
            ScreenplayElementStyleID.general: "G",
            ScreenplayElementStyleID.sceneHeading: "S",
            ScreenplayElementStyleID.action: "A",
            ScreenplayElementStyleID.character: "C",
            ScreenplayElementStyleID.parenthetical: "P",
            ScreenplayElementStyleID.dialogue: "D",
            ScreenplayElementStyleID.transition: "T",
            ScreenplayElementStyleID.shot: "H",
            ScreenplayElementStyleID.synopsis: "0",
            ScreenplayElementStyleID.note: "4"
        ]
        private static let chooserOrder = [
            ScreenplayElementStyleID.general, ScreenplayElementStyleID.sceneHeading,
            ScreenplayElementStyleID.action, ScreenplayElementStyleID.character,
            ScreenplayElementStyleID.parenthetical, ScreenplayElementStyleID.dialogue,
            ScreenplayElementStyleID.transition, ScreenplayElementStyleID.shot
        ]

        /// Letters pick an element while the chooser is open; nothing else
        /// typed reaches the paper then.
        private func handleChooserKey(_ event: NSEvent) -> Bool {
            guard let elementChooser else { return false }
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let key = event.charactersIgnoringModifiers?.uppercased(), key.count == 1,
                  key.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else { return false }
            if let row = elementChooser.styleIDs.firstIndex(where: { Self.chooserKeys[$0] == key }) {
                pickElement(at: row, in: elementChooser)
            }
            return true
        }

        private func pickElement(at row: Int, in chooser: ElementChooserSession) {
            guard chooser.styleIDs.indices.contains(row) else { return }
            dismissPicker()
            applyElement(chooser.styleIDs[row], paragraphIndex: chooser.targetIndex)
        }

        // MARK: Typing

        /// Final Draft capitalises the first letter of action, dialogue and
        /// general text, and the first letter after ". ", "? " or "! ".
        private func capitalizesTypedLetter() -> Bool {
            guard let textView, textView.selectedRange().length == 0,
                  let paragraph = currentParagraph(), let style = lastPublishedStyle else { return false }
            let caret = textView.selectedRange().location
            let start = paragraph.utf16Range.location
            guard caret >= start else { return false }
            let before = (textView.string as NSString).substring(with: NSRange(location: start, length: caret - start))
            return ScreenplayKeyFlow.capitalizesLetter(in: style.baseType, after: before)
        }

        private func modifierFlagsDidChange(_ flags: NSEvent.ModifierFlags) {
            let held = flags.intersection([.command, .control, .option, .shift])
            let hint: String? = switch held {
            case [.command]: ScreenplayKeyFlow.heldModifierHint(parent.elementStyles, control: false)
            case [.command, .control]: ScreenplayKeyFlow.heldModifierHint(parent.elementStyles, control: true)
            default: nil
            }
            parent.controller.setHeldModifierHint(hint)
        }

        private func publishHint() {
            guard let textView, let style = lastPublishedStyle else { return }
            let selection = textView.selectedRange()
            var hint = "就绪"
            if selection.length == 0, elementChooser == nil, let paragraph = currentParagraph() {
                let position = keyFlowPosition(paragraph, style: style, caret: selection.location)
                hint = ScreenplayKeyFlow.hint(
                    position,
                    smartType: smartType?.context.kind,
                    typedSmartType: !(smartType?.context.typed.isEmpty ?? true),
                    next: self.style(withID: style.nextStyleID)?.displayName ?? FountainElementType.action.rawValue,
                    name: { type in self.style(withID: self.builtInStyleID(for: type))?.displayName ?? type.rawValue }
                )
            }
            parent.controller.setInputHint(hint)
        }

        private func restoreCommandSnapshot(_ snapshot: EditorCommandSnapshot) {
            guard let textView, let storage = textView.textStorage,
                  textView.textLayoutManager != nil,
                  snapshot.documentID == parent.studioSession?.workspace.projectID,
                  parent.studioSession?.isCurrentDocument != false else { return }
            cancelDeferredWork()
            let inverse = commandSnapshot(in: textView)
            let undoManager = screenplayUndoManager
            undoManager.registerUndo(withTarget: self) { coordinator in
                coordinator.restoreCommandSnapshot(inverse)
            }
            undoManager.disableUndoRegistration()
            isApplyingStyles = true
            ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                storage.setAttributedString(snapshot.content)
            }
            parent.paragraphAssignments = snapshot.assignments
            lastAssignments = snapshot.assignments
            invalidateParagraphCache()
            let location = min(snapshot.selection.location, storage.length)
            textView.setSelectedRange(NSRange(
                location: location,
                length: min(snapshot.selection.length, storage.length - location)
            ))
            isApplyingStyles = false
            applyStyles()
            textView.didChangeText()
            if let data = snapshot.documentOptionsData { parent.studioSession?.workspace.documentOptionsData = data }
            if let data = snapshot.productionOptionsData { parent.studioSession?.workspace.productionOptionsData = data }
            if let data = snapshot.sceneRecordsData { parent.studioSession?.workspace.sceneRecordsData = data }
            if let session = parent.studioSession, snapshot.documentID != nil {
                // nil is a real pre-adoption revision state and must also be
                // restored. Redo captures the post-commit metadata above.
                session.project.currentEpisode?.activeRevisionID = snapshot.activeRevisionID
                if let data = snapshot.adoptedScenesData { session.project.currentEpisode?.adoptedScenesData = data }
            }
            configureStudio()
            applyStyles()
            publishTextIfNeeded()
            updateCurrentElement()
            undoManager.enableUndoRegistration()
        }

        private func restoreAssignments(_ assignments: [ScreenplayParagraphElementAssignment]) {
            let currentAssignments = parent.paragraphAssignments
            textView?.undoManager?.registerUndo(withTarget: self) { coordinator in
                coordinator.restoreAssignments(currentAssignments)
            }
            lastAssignments = assignments
            parent.paragraphAssignments = assignments
        }

        private enum ElementCycleDirection: Equatable {
            case forward
            case backward
        }

        /// Shift-Tab, a selection, and elements Final Draft does not have step
        /// through the element list. Custom elements take part this way.
        private func cycleElement(
            from paragraph: FountainParagraphSnapshot,
            direction: ElementCycleDirection,
            textView: NSTextView
        ) -> Bool {
            let styles = parent.elementStyles
            guard !styles.isEmpty else { return false }

            let currentID = styleForParagraph(paragraph).id
            let currentIndex = styles.firstIndex { $0.id == currentID } ?? 0
            let nextIndex: Int
            switch direction {
            case .forward:
                nextIndex = (currentIndex + 1) % styles.count
            case .backward:
                nextIndex = (currentIndex - 1 + styles.count) % styles.count
            }
            let nextStyleID = styles[nextIndex].id
            let selection = textView.selectedRange()
            guard selection.length > 0 else {
                applyElement(nextStyleID, to: paragraph)
                return true
            }

            let window = parent.proposalFrame?.window(length: (textView.string as NSString).length)
            let selectedParagraphs = paragraphSnapshots().filter { paragraph in
                guard NSIntersectionRange(paragraph.utf16Range, selection).length > 0 else { return false }
                guard let window else { return true }
                return paragraph.utf16Range.location >= window.location
                    && paragraph.utf16Range.location < NSMaxRange(window)
            }
            guard !selectedParagraphs.isEmpty else {
                if window != nil { refuseProposalEdit() }
                return true
            }

            var assignments = parent.paragraphAssignments
            let selectedIndices = Set(selectedParagraphs.map(\.index))
            assignments.removeAll {
                selectedIndices.contains($0.paragraphIndex)
            }
            assignments.append(contentsOf: selectedParagraphs.map {
                ScreenplayParagraphElementAssignment(
                    paragraphIndex: $0.index,
                    elementStyleID: nextStyleID,
                    textFingerprint: paragraphFingerprint($0.trimmedText)
                )
            })
            assignments.sort { $0.paragraphIndex < $1.paragraphIndex }
            lastAssignments = assignments
            parent.paragraphAssignments = assignments
            applyStyles(in: selection)
            synchronizeAssignmentsFromTextStorage()
            updateCurrentElement()
            textView.window?.makeFirstResponder(textView)
            return true
        }

        func focus(scene index: Int) {
            guard let textView else { return }
            lastFocusedScene = index
            let target = FountainParser.characterRange(
                forSceneAt: index,
                in: textView.string
            ) ?? NSRange(
                location: 0,
                length: min(textView.string.isEmpty ? 0 : 1, 1)
            )
            textView.scrollRangeToVisible(
                NSRange(location: target.location, length: min(target.length, 1))
            )
        }

        func focusEditor() {
            guard let textView else { return }
            textView.window?.makeFirstResponder(textView)
        }

        /// Formal text around a trial stays exact. Say so quietly; the caret
        /// does not jump and nothing is written.
        func refuseProposalEdit() {
            NSSound.beep()
            parent.onRefusedEdit?()
        }

        /// The trial window, its changed lines and deletion points, drawn in the
        /// paper's margin. Labels, not colour alone, distinguish the trial.
        func updateProposalMarks() {
            lastProposalFrame = parent.proposalFrame
            guard let paper = textView as? ScreenplayPaperTextView else { return }
            guard let frame = parent.proposalFrame else {
                paper.proposalMarks = nil
                return
            }
            let value = paper.string as NSString
            let window = frame.window(length: value.length)
            let candidate = value.substring(with: window)
            let hunks = ProposalDiff.hunks(original: frame.original, candidate: candidate)
            paper.proposalMarks = ScreenplayProposalMarks(
                window: window,
                changed: hunks.filter { !$0.isPureDeletion }.map {
                    NSRange(location: window.location + $0.candidateRange.location, length: $0.candidateRange.length)
                },
                deletions: hunks.filter(\.isPureDeletion).map { window.location + $0.candidateRange.location })
        }

        func applyElement(_ styleID: String, paragraphIndex: Int? = nil) {
            ensureParagraphCache()
            // The caret is the line the writer is looking at. The remembered
            // index is only a fallback if the menu stole the selection.
            if let live = currentParagraph() {
                applyElement(styleID, to: live)
                return
            }
            if let paragraphIndex,
               let paragraph = paragraphCache.snapshots.first(where: { $0.index == paragraphIndex }) {
                applyElement(styleID, to: paragraph)
                return
            }
        }

        private func ensureParagraphCache() {
            guard paragraphCache.snapshots.isEmpty, let text = textView?.string, !text.isEmpty else { return }
            paragraphCache.replaceAll(text)
        }

        private func applyElement(
            _ styleID: String,
            paragraphIndex: Int
        ) {
            guard let paragraph = paragraphSnapshots().first(where: {
                $0.index == paragraphIndex
            }) else { return }
            applyElement(styleID, to: paragraph)
        }

        private func applyElement(
            _ styleID: String,
            to paragraph: FountainParagraphSnapshot
        ) {
            guard let style = style(withID: styleID), let textView, let storage = textView.textStorage else { return }
            if let frame = parent.proposalFrame {
                let window = frame.window(length: storage.length)
                guard paragraph.utf16Range.location >= window.location,
                      paragraph.utf16Range.location < max(NSMaxRange(window), window.location + 1) else {
                    refuseProposalEdit()
                    return
                }
            }
            setAssignment(
                styleID: style.id,
                paragraphIndex: paragraph.index,
                fingerprint: paragraphFingerprint(paragraph.trimmedText)
            )
            applyStyles(in: paragraph.utf16Range)
            // Inference must not paint over the element the user just chose.
            if paragraph.utf16Range.length > 0, paragraph.utf16Range.location < storage.length {
                ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                    storage.beginEditing()
                    storage.setAttributes(attributes(for: style), range: paragraph.utf16Range)
                    storage.addAttribute(.screenplayExplicitElementStyleID, value: style.id, range: paragraph.utf16Range)
                    storage.endEditing()
                }
            }
            publishTextIfNeeded()
            synchronizeAssignmentsFromTextStorage()
            updateCurrentElement()
            textView.window?.makeFirstResponder(textView)
        }

        /// Final Draft's Elements chooser: Return on an empty line, or
        /// 格式 ▸ 更改元素为 ▸ 选择剧本元素…. Letters pick, as in Final Draft.
        func showElementMenu() {
            guard let textView, textView.isEditable, !textView.hasMarkedText(),
                  let paragraph = currentParagraph() else { return }
            dismissPicker()
            let styles = parent.elementStyles
            let ordered = Self.chooserOrder.compactMap { id in styles.first { $0.id == id } }
                + styles.filter { !Self.chooserOrder.contains($0.id) }
            guard !ordered.isEmpty else { return }
            let current = FountainElementMenuPolicy.defaultStyleID(
                predictedStyleID: lastPublishedStyle?.id ?? parent.controller.currentElementID,
                availableStyleIDs: ordered.map(\.id)
            )
            elementChooser = ElementChooserSession(
                targetIndex: paragraph.index,
                styleIDs: ordered.map(\.id),
                selection: textView.selectedRange()
            )
            showPicker(title: "元素",
                       rows: ordered.map { .init(key: Self.chooserKeys[$0.id], title: $0.displayName) },
                       highlighted: ordered.firstIndex { $0.id == current } ?? 0)
            publishHint()
        }

        func makeElementMenu() -> NSMenu? {
            guard !parent.elementStyles.isEmpty else { return nil }
            let menu = NSMenu(title: "剧本元素")
            menu.autoenablesItems = false
            for style in parent.elementStyles {
                let prefix = style.shortcutKey
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty
                    ? ""
                    : "\(style.shortcutHint)　"
                let item = NSMenuItem(
                    title: "\(prefix)\(style.displayName)",
                    action: #selector(selectElementFromMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = style.id
                item.state = style.id == parent.controller.currentElementID
                    ? .on
                    : .off
                item.isEnabled = true
                menu.addItem(item)
            }
            return menu
        }

        @objc private func selectElementFromMenu(_ sender: NSMenuItem) {
            guard let styleID = sender.representedObject as? String else { return }
            applyElement(styleID)
        }

        /// One full parse of a large paste, off the main actor. The main actor
        /// only stores the finished paragraph index and restyles in chunks.
        func scheduleFullParseOffMain(_ text: String) {
            fullParseGeneration += 1
            let generation = fullParseGeneration
            fullParsePending = true
            let names = paragraphCache.knownCharacterNames
            fullParseTask?.cancel()
            fullParseTask = Task { @MainActor [weak self] in
                let snapshots = await Task.detached(priority: .userInitiated) {
                    FountainParser.paragraphs(in: text, knownCharacterNames: names)
                }.value
                guard let self, generation == self.fullParseGeneration else { return }
                let live = self.textView?.string ?? text
                if live != text {
                    self.scheduleFullParseOffMain(live)
                    return
                }
                self.paragraphCache.adoptFullParse(snapshots, utf16Length: (text as NSString).length)
                self.fullParsePending = false
                self.fullParseTask = nil
                if (text as NSString).length >= FountainParagraphIndex.fullParseUTF16Threshold {
                    self.beginLargeRestyle()
                } else {
                    self.applyStyles()
                }
            }
        }

        private func applyProvisionalVisibleStyle() {
            guard let textView, let storage = textView.textStorage,
                  !textView.hasMarkedText(),
                  let action = style(withID: builtInStyleID(for: .action)),
                  let visible = currentVisibleRange(), visible.length > 0 else { return }
            let range = NSIntersectionRange(visible, NSRange(location: 0, length: storage.length))
            guard range.length > 0 else { return }
            isApplyingStyles = true
            ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                storage.beginEditing()
                storage.setAttributes(attributes(for: action), range: range)
                storage.endEditing()
            }
            isApplyingStyles = false
        }

        func beginLargeRestyle() {
            restyleGeneration += 1
            let generation = restyleGeneration
            chunkRestylePending = true
            restyleTask?.cancel()
            let paragraphs = paragraphSnapshots()
            guard !paragraphs.isEmpty else {
                chunkRestylePending = false
                return
            }
            let head = paragraphs.prefix(48)
            if let first = head.first, let last = head.last {
                let length = max(0, NSMaxRange(last.utf16Range) - first.utf16Range.location)
                applyStyles(in: NSRange(location: first.utf16Range.location, length: length), allowChunk: false)
            }
            restyleTask = Task { @MainActor [weak self] in
                guard let self else { return }
                var cursor = min(48, paragraphs.count)
                while cursor < self.paragraphCache.snapshots.count {
                    if Task.isCancelled || generation != self.restyleGeneration { return }
                    let snapshots = self.paragraphCache.snapshots
                    let upper = min(cursor + 48, snapshots.count)
                    guard cursor < upper else { break }
                    let start = snapshots[cursor].utf16Range.location
                    let end = NSMaxRange(snapshots[upper - 1].utf16Range)
                    let chunk = NSRange(location: start, length: max(0, end - start))
                    self.applyStyles(in: chunk, allowChunk: false)
                    if let caret = self.textView?.selectedRange().location,
                       caret >= chunk.location, caret <= start + chunk.length {
                        self.updateCurrentElement()
                    }
                    if let visible = self.currentVisibleRange(), visible.location > end {
                        self.applyStyles(in: visible, allowChunk: false)
                    }
                    cursor = upper
                    await Task.yield()
                }
                if generation == self.restyleGeneration {
                    self.chunkRestylePending = false
                    self.scheduleAssignmentSynchronization()
                }
            }
        }

        /// 打字机：打字时把光标所在行移到可见区域约三分之一处，文字随打字向上走。
        /// 光标移动、点击和滚动都不调整，与 Final Draft 一致。
        private func keepTypingSpotForTypewriter() {
            guard parent.typewriterEnabled, let textView, let scroll = textView.enclosingScrollView,
                  !textView.hasMarkedText(),
                  let caret = ScreenplayTextLayoutGeometry.caretRect(atUTF16: textView.selectedRange().location, in: textView)
            else { return }
            let clip = scroll.contentView
            let origin = textView.textContainerOrigin
            let target = ScreenplayTypewriter.scrollOriginY(caretMidY: caret.midY + origin.y, visibleHeight: clip.bounds.height)
            let maxY = max(0, textView.frame.height - clip.bounds.height)
            let y = min(max(0, target), maxY)
            guard abs(y - clip.bounds.origin.y) > 2 else { return }
            clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: y))
            scroll.reflectScrolledClipView(clip)
        }

        private func currentVisibleRange() -> NSRange? {
            guard let textView, textView.textLayoutManager != nil else { return nil }
            let origin = textView.textContainerOrigin
            let rect = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: 0, dy: -40)
            guard rect.height > 1, rect.width > 1 else { return nil }
            let characters = ScreenplayTextLayoutGeometry.visibleCharacterRange(in: textView, containerRect: rect)
            guard characters.length > 0 else { return nil }
            return NSRange(location: characters.location, length: min(characters.length, 4_000))
        }

        func applyStyles(in requestedRange: NSRange? = nil, allowChunk: Bool = true) {
            guard let textView,
                  let storage = textView.textStorage else { return }
            guard !textView.hasMarkedText() else {
                needsRestyleAfterComposition = true
                return
            }
            let editedLength = requestedRange?.length ?? storage.length
            if allowChunk, storage.length >= 2_000, editedLength >= 2_000 {
                beginLargeRestyle()
                return
            }
            let selectedRange = textView.selectedRange()
            // endEditing can invalidate layout and scroll before selection is restored.
            let origin = (textView as? ScreenplayPaperTextView)?.scrollOrigin
            lastZoomScale = parent.zoomScale
            lastAssignments = parent.paragraphAssignments
            lastElementStyles = parent.elementStyles

            isApplyingStyles = true
            ScreenplayTextLayoutGeometry.performEditingTransaction(in: textView) {
                storage.beginEditing()

                let paragraphs = paragraphSnapshots()
                // Old revisions remain immutable; repair their presentation with
                // the same narrow rule used when loading a live workspace.
                let source = parent.paragraphAssignments
                let prefixWindow = editedLength >= 400 ? 0 : 2
                // A toolbar command can change any paragraph, including an existing
                // middle assignment without changing its ID. Endpoint/count tokens
                // leave the old format cached, even though the model was updated.
                // 前缀沿用只在小改动（prefixWindow > 0）时用到，大段粘贴不必统计。
                let liveFingerprints = prefixWindow > 0
                    ? Set(paragraphs.map { $0.trimmedText })
                    : []
                let key = AssignmentLookupKey(assignments: source,
                    validStyleIDs: Set(parent.elementStyles.map(\.id)), prefixWindow: prefixWindow,
                    liveFingerprints: liveFingerprints)
                if key != preparedLookupKey || preparedLookup == nil {
                    renderingAssignments = ScreenplayParagraphAssignmentReconciler
                        .migratingLegacyBlanketSceneHeadingAssignments(source, paragraphs: paragraphs)
                    preparedLookup = ScreenplayParagraphAssignmentReconciler.AssignmentLookup(
                        assignments: renderingAssignments,
                        validStyleIDs: key.validStyleIDs,
                        prefixWindow: prefixWindow,
                        liveFingerprints: key.liveFingerprints
                    )
                    preparedLookupKey = key
                }
                activeLookup = preparedLookup
                defer { activeLookup = nil }
                if renderingAssignments != parent.paragraphAssignments {
                    storage.removeAttribute(.screenplayExplicitElementStyleID,
                        range: NSRange(location: 0, length: storage.length))
                }
                var explicitCue = ExplicitCueFollow()
                let dialogueStyle = style(withID: builtInStyleID(for: .dialogue))
                if let requestedRange,
                   let first = paragraphs.firstIndex(where: { paragraph in
                       paragraph.utf16Range.length > 0
                           && NSIntersectionRange(paragraph.utf16Range, requestedRange).length > 0
                   }) {
                    let seedStart = max(0, first - 4)
                    for paragraph in paragraphs[seedStart..<first] where paragraph.utf16Range.length > 0 {
                        let explicitStyleID = explicitStyleID(for: paragraph)
                        let resolved = explicitStyleID.flatMap { style(withID: $0) }
                            ?? styleForParagraph(paragraph)
                        explicitCue.note(
                            trimmed: paragraph.trimmedText,
                            base: resolved.baseType,
                            explicitCharacter: explicitStyleID != nil
                                && (resolved.baseType == .character || resolved.baseType == .dualDialogue)
                        )
                    }
                }
                for paragraph in paragraphs {
                    guard paragraph.utf16Range.length > 0 else { continue }
                    guard requestedRange == nil
                            || NSIntersectionRange(
                                paragraph.utf16Range,
                                requestedRange!
                            ).length > 0 else {
                        continue
                    }

                    let explicitStyleID = explicitStyleID(for: paragraph)
                    var resolvedStyle = explicitStyleID.flatMap {
                        style(withID: $0)
                    }
                        ?? styleForParagraph(paragraph)
                    if paragraph.trimmedText.isEmpty {
                        explicitCue.note(trimmed: "", base: resolvedStyle.baseType, explicitCharacter: false)
                    } else if explicitStyleID == nil,
                              let upgraded = explicitCue.upgradedStyle(
                                for: paragraph.trimmedText,
                                current: resolvedStyle,
                                dialogue: dialogueStyle
                              ) {
                        resolvedStyle = upgraded
                        explicitCue.note(
                            trimmed: paragraph.trimmedText,
                            base: .dialogue,
                            explicitCharacter: false
                        )
                    } else {
                        explicitCue.note(
                            trimmed: paragraph.trimmedText,
                            base: resolvedStyle.baseType,
                            explicitCharacter: explicitStyleID != nil
                                && (resolvedStyle.baseType == .character || resolvedStyle.baseType == .dualDialogue)
                        )
                    }

                    storage.setAttributes(
                        attributes(for: resolvedStyle),
                        range: paragraph.utf16Range
                    )
                    // Fountain blank lines delimit elements. Their spacing is
                    // already represented by the element styles, so do not add a
                    // second full-height paragraph for each source delimiter.
                    if paragraph.trimmedText.isEmpty || (lastDocumentOptions?.projectFormat == .shortDrama && resolvedStyle.baseType == .pageBreak) {
                        let separator = NSMutableParagraphStyle()
                        separator.minimumLineHeight = 0.01
                        separator.maximumLineHeight = 0.01
                        storage.addAttributes([.paragraphStyle: separator,
                            .font: NSFont.systemFont(ofSize: 0.01),
                            .screenplayStartsNewPage: false], range: paragraph.utf16Range)
                        if resolvedStyle.baseType == .pageBreak {
                            storage.addAttribute(.screenplayHiddenMarkup, value: true, range: paragraph.utf16Range)
                        }
                    } else if let layout = (attributes(for: resolvedStyle)[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                        // A manually wrapped action/dialogue remains one element.
                        // Hoist the main-actor-isolated style values out of the
                        // autoclosure; a local function does not inherit the
                        // coordinator's isolation in Swift 6 strict concurrency.
                        let resolvedBaseType = resolvedStyle.baseType
                        let resolvedStyleID = resolvedStyle.id
                        @MainActor
                        func continues(_ previous: FountainParagraphSnapshot, _ next: FountainParagraphSnapshot) -> Bool {
                            guard !previous.trimmedText.isEmpty, !next.trimmedText.isEmpty else { return false }
                            guard resolvedBaseType == .action || resolvedBaseType == .dialogue else { return false }
                            return styleForParagraph(previous).id == resolvedStyleID
                                && styleForParagraph(next).id == resolvedStyleID
                                && !next.trimmedText.hasPrefix("!")
                        }
                        if paragraph.index > 0, continues(paragraphs[paragraph.index - 1], paragraph) {
                            layout.paragraphSpacingBefore = 0
                        }
                        if paragraph.index + 1 < paragraphs.count, continues(paragraph, paragraphs[paragraph.index + 1]) {
                            layout.paragraphSpacing = 0
                        }
                        storage.addAttribute(.paragraphStyle, value: layout, range: paragraph.utf16Range)
                    }
                    if let explicitStyleID,
                       style(withID: explicitStyleID) != nil {
                        storage.addAttribute(
                            .screenplayExplicitElementStyleID,
                            value: explicitStyleID,
                            range: paragraph.utf16Range
                        )
                    } else {
                        storage.removeAttribute(
                            .screenplayExplicitElementStyleID,
                            range: paragraph.utf16Range
                        )
                    }
                }

                if let container = textView.textContainer as? ScreenplayPageTextContainer {
                    container.sentenceRanges = []
                    if lastDocumentOptions?.breakAtSentences == true, storage.length < 12_000 {
                        for paragraph in paragraphs where [.action, .dialogue, .dualDialogue].contains(styleForParagraph(paragraph).baseType) {
                            let raw = paragraph.rawText as NSString
                            raw.enumerateSubstrings(in: NSRange(location: 0, length: raw.length), options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
                                container.sentenceRanges.append(NSRange(location: paragraph.utf16Range.location + range.location, length: range.length))
                            }
                        }
                    }
                }
                applyProductionAttributes(to: storage)
                // Source control prefixes are never printable, even when the
                // author explicitly changes an element or uses revision colours.
                for paragraph in paragraphs {
                    let length = paragraph.rawText.hasPrefix(">>") ? 2
                        : ["!", "@", ">"].contains(where: paragraph.rawText.hasPrefix) ? 1 : 0
                    guard length > 0, paragraph.utf16Range.length >= length else { continue }
                    storage.addAttributes([.foregroundColor: NSColor.clear,
                        .font: NSFont.systemFont(ofSize: 0.01), .strokeWidth: 0,
                        .screenplayHiddenMarkup: true],
                        range: NSRange(location: paragraph.utf16Range.location, length: length))
                }
                storage.endEditing()
            }
            textView.setSelectedRange(
                NSRange(
                    location: min(selectedRange.location, storage.length),
                    length: min(
                        selectedRange.length,
                        max(storage.length - selectedRange.location, 0)
                    )
                )
            )
            if let origin { (textView as? ScreenplayPaperTextView)?.restoreScrollOrigin(origin) }
            isApplyingStyles = false
            pendingEditedRange = nil
            (textView as? ScreenplayPaperTextView)?.invalidatePagination()
            updateTypingAttributes()
        }

        func updateCurrentElement() {
            // The typewriter mark follows the caret, so it is redrawn on every move.
            if let paper = textView as? ScreenplayPaperTextView, paper.typewriterMarkStyle != .none {
                paper.needsDisplay = true
            }
            guard let textView else { return }
            let selection = textView.selectedRange()
            // The empty EOF paragraph has no painted character. Reading the
            // preceding newline would reset its chosen format and typing style.
            if let paragraph = currentParagraph(), paragraph.utf16Range.length == 0 {
                publishElement(styleForParagraph(paragraph), paragraphIndex: paragraph.index, selection: selection)
                return
            }
            if let style = paintedStyle(at: selection.location) {
                let index = paragraphCache.snapshots.isEmpty
                    ? (currentParagraph()?.index ?? 0)
                    : (paragraphCache.snapshot(containingUTF16Location: selection.location)?.index ?? 0)
                publishElement(style, paragraphIndex: index, selection: selection)
                return
            }
            guard let paragraph = currentParagraph() else { return }
            publishElement(
                styleForParagraph(paragraph),
                paragraphIndex: paragraph.index,
                selection: selection
            )
        }

        private func publishElement(
            _ style: ScreenplayElementStyleDefinition,
            paragraphIndex: Int,
            selection: NSRange
        ) {
            let next = self.style(withID: style.nextStyleID)
            let context = FountainCursorContext(
                elementID: style.id,
                elementName: style.displayName,
                nextElementID: next?.id ?? ScreenplayElementStyleID.action,
                nextElementName: next?.displayName
                    ?? FountainElementType.action.rawValue,
                paragraphIndex: paragraphIndex,
                selectedRange: selection
            )
            parent.controller.updateCursor(
                elementID: style.id,
                elementName: context.elementName,
                nextElementID: context.nextElementID,
                nextElementName: context.nextElementName,
                paragraphIndex: paragraphIndex
            )
            publishCursorContext(context)
            updateTypingAttributes(style)
            lastPublishedStyle = style
            publishHint()
        }

        /// The style already painted on this character. Clicks read it directly
        /// so the toolbar matches the paper without reparsing the episode.
        private func paintedStyle(at location: Int) -> ScreenplayElementStyleDefinition? {
            guard let storage = textView?.textStorage, storage.length > 0 else { return nil }
            let index = min(max(location, 0), storage.length - 1)
            let explicit = storage.attribute(
                .screenplayExplicitElementStyleID,
                at: index,
                effectiveRange: nil
            ) as? String
            let painted = storage.attribute(
                .screenplayElementStyleID,
                at: index,
                effectiveRange: nil
            ) as? String
            return style(withID: explicit ?? painted)
        }

        private func publishCursorContext(_ context: FountainCursorContext) {
            guard lastPublishedCursorContext != context else { return }
            lastPublishedCursorContext = context
            let publish: @MainActor @Sendable () -> Void = { [weak self] in
                guard let self, self.parent.cursorContext != context else { return }
                self.parent.cursorContext = context
            }
            // Selection changes publish immediately. updateNSView still defers
            // one turn so SwiftUI does not see a state write inside its own pass.
            if isInsideRepresentableUpdate {
                DispatchQueue.main.async(execute: publish)
            } else {
                publish()
            }
        }

        private func currentParagraph() -> FountainParagraphSnapshot? {
            guard let textView else { return nil }
            let location = textView.selectedRange().location
            let length = (textView.string as NSString).length
            guard location >= 0, location <= length else { return nil }
            if paragraphCache.snapshots.isEmpty {
                let length = (textView.string as NSString).length
                if fullParsePending || length >= FountainParagraphIndex.fullParseUTF16Threshold {
                    return nil
                }
                paragraphCache.replaceAll(textView.string)
            }
            return paragraphCache.snapshot(containingUTF16Location: location)
        }

        private func updateTypingAttributes(
            _ explicitStyle: ScreenplayElementStyleDefinition? = nil
        ) {
            guard let textView else { return }
            let style = explicitStyle
                ?? currentParagraph().map(styleForParagraph)
                ?? self.style(withID: builtInStyleID(for: .action))
            if let style {
                var typingAttributes = attributes(for: style)
                if let storage = textView.textStorage, storage.length > 0 {
                    let index = min(max(textView.selectedRange().location, 0), storage.length - 1)
                    if let explicitStyleID = storage.attribute(
                        .screenplayExplicitElementStyleID,
                        at: index,
                        effectiveRange: nil
                    ) as? String {
                        typingAttributes[.screenplayExplicitElementStyleID] = explicitStyleID
                    }
                }
                textView.typingAttributes = typingAttributes
            }
        }

        private func styleForParagraph(
            _ paragraph: FountainParagraphSnapshot
        ) -> ScreenplayElementStyleDefinition {
            if let explicitStyleID = explicitStyleID(for: paragraph),
               let explicitStyle = style(withID: explicitStyleID) {
                return explicitStyle
            }

            let inferredID = builtInStyleID(for: paragraph.inferredType)
            return style(withID: inferredID)
                ?? parent.elementStyles.first {
                    $0.baseType == paragraph.inferredType
                }
                ?? parent.elementStyles.first
                ?? ScreenplayElementStyleDefinition.defaultStyles[0]
        }

        private func style(
            withID styleID: String?
        ) -> ScreenplayElementStyleDefinition? {
            guard let styleID else { return nil }
            return parent.elementStyles.first { $0.id == styleID }
        }

        private func builtInStyleID(for type: FountainElementType) -> String {
            switch type {
            case .general: ScreenplayElementStyleID.general
            case .sceneHeading: ScreenplayElementStyleID.sceneHeading
            case .action: ScreenplayElementStyleID.action
            case .character: ScreenplayElementStyleID.character
            case .parenthetical: ScreenplayElementStyleID.parenthetical
            case .dialogue: ScreenplayElementStyleID.dialogue
            case .dualDialogue: ScreenplayElementStyleID.dualDialogue
            case .transition: ScreenplayElementStyleID.transition
            case .shot: ScreenplayElementStyleID.shot
            case .lyrics: ScreenplayElementStyleID.lyrics
            case .section: ScreenplayElementStyleID.section
            case .synopsis: ScreenplayElementStyleID.synopsis
            case .note: ScreenplayElementStyleID.note
            case .pageBreak: ScreenplayElementStyleID.pageBreak
            }
        }

        private func setAssignment(
            styleID: String,
            paragraphIndex: Int,
            fingerprint: String
        ) {
            var assignments = parent.paragraphAssignments
            assignments.removeAll { $0.paragraphIndex == paragraphIndex }
            assignments.append(
                ScreenplayParagraphElementAssignment(
                    paragraphIndex: paragraphIndex,
                    elementStyleID: styleID,
                    textFingerprint: fingerprint
                )
            )
            assignments.sort { $0.paragraphIndex < $1.paragraphIndex }
            lastAssignments = assignments
            suppressNextAssignmentRestyle = true
            parent.paragraphAssignments = assignments
        }

        private func synchronizeAssignmentsFromTextStorage() {
            guard let textView, let storage = textView.textStorage else { return }
            let previous = parent.paragraphAssignments
            let paragraphs = paragraphSnapshots()
            var attributedStyleIDs: [Int: String] = [:]

            for paragraph in paragraphs {
                if paragraph.utf16Range.length > 0,
                   paragraph.utf16Range.location < storage.length,
                   let explicitStyleID = storage.attribute(
                        .screenplayExplicitElementStyleID,
                        at: paragraph.utf16Range.location,
                        effectiveRange: nil
                    ) as? String {
                    attributedStyleIDs[paragraph.index] = explicitStyleID
                }
            }

            let assignments = ScreenplayParagraphAssignmentReconciler.reconcile(
                paragraphs: paragraphs,
                previous: previous,
                attributedStyleIDs: attributedStyleIDs,
                validStyleIDs: Set(parent.elementStyles.map(\.id))
            )

            if assignments != previous {
                lastAssignments = assignments
                suppressNextAssignmentRestyle = true
                parent.paragraphAssignments = assignments
            }
        }

        private func attributes(
            for style: ScreenplayElementStyleDefinition
        ) -> [NSAttributedString.Key: Any] {
            if let cached = attributeCache[style.id] {
                return cached
            }
            let scale = min(max(parent.zoomScale, 0.5), 3.0)
            let size = CGFloat(style.fontSize) * scale
            let face = ScreenplayElementFontFace.resolve(style, size: size)
            let font = face.font

            let paragraph = NSMutableParagraphStyle()
            let options = lastDocumentOptions ?? ScreenplayDocumentOptions()
            let contentLeftInches = options.marginLeft / 72
            let contentRightInches = (options.pageWidth - options.marginRight) / 72
            var leftInches = style.leftIndentInches
            var rightInches = style.rightBoundaryInches
            if style.alignment == .center {
                // 居中段落必须对称，否则短中文名看起来偏一边。
                // 以纸心为基准重新对称化：任何存量脏数据都无法再把人物顶偏。
                let paperCenter = (contentLeftInches + contentRightInches) / 2
                let width = max(0.5, rightInches - leftInches)
                leftInches = paperCenter - width / 2
                rightInches = paperCenter + width / 2
            }
            let leftIndent = max(
                0,
                CGFloat(leftInches - contentLeftInches) * 72 * scale
            )
            paragraph.alignment = style.alignment.nsTextAlignment
            paragraph.headIndent = leftIndent
            paragraph.firstLineHeadIndent = leftIndent
            paragraph.tailIndent = min(
                0,
                CGFloat(rightInches - contentRightInches) * 72 * scale
            )
            paragraph.paragraphSpacingBefore = CGFloat(style.spacingBefore) * scale
            paragraph.paragraphSpacing = CGFloat(style.spacingAfter) * scale
            let spacing: Double = switch options.lineSpacing {
            case "Very Tight": 0.85
            case "Tight": 0.93
            case "Loose": 1.15
            default: 1
            }
            // 行高只用倍数。夹死成字号会裁切 Courier 里没有的中文回退字形。
            paragraph.lineHeightMultiple = CGFloat(max(style.lineSpacing, 0.8) * spacing)
            paragraph.minimumLineHeight = 0
            paragraph.maximumLineHeight = 0

            let foreground = NSColor(studioHex: options.textColorHex) ?? ScreenplayEditorPalette.primaryText

            var result: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: foreground,
                .paragraphStyle: paragraph,
                .screenplayElementStyleID: style.id,
                .screenplayStartsNewPage: style.startsNewPage || style.baseType == .pageBreak,
                .screenplayUppercase: style.isUppercase
            ]
            if face.syntheticBold {
                result[.strokeWidth] = -2.4
            }
            if let obliqueness = face.obliqueness {
                result[.obliqueness] = obliqueness
            }
            attributeCache[style.id] = result
            return result
        }

        func flushPendingChanges() -> String? {
            guard let textView else { return nil }
            cancelDeferredWork()
            // Every save flushes. Dropping an index that already matches the
            // text made the next keystroke reparse the whole episode.
            if !paragraphCache.matches(utf16Length: (textView.string as NSString).length) {
                invalidateParagraphCache()
            }
            synchronizeAssignmentsFromTextStorage()
            let value = textView.string
            if value != lastRepresentedText {
                lastRepresentedText = value
                parent.text = value
            }
            return value
        }

        func cancelDeferredWork() {
            textPublicationTask?.cancel()
            textPublicationTask = nil
            assignmentSyncTask?.cancel()
            assignmentSyncTask = nil
        }

        func invalidateParagraphCache() {
            cachedParagraphs = nil
            paragraphCache.invalidate()
        }

        func invalidateAttributeCache() {
            attributeCache.removeAll(keepingCapacity: true)
        }

        private struct ExplicitCueFollow {
            private enum Kind {
                case none
                case cue(Int)
                case speech
            }

            private var kind: Kind = .none

            mutating func note(trimmed: String, base: FountainElementType, explicitCharacter: Bool) {
                if trimmed.isEmpty {
                    switch kind {
                    case .cue(0): kind = .cue(1)
                    case .cue, .speech: kind = .none
                    case .none: break
                    }
                    return
                }
                if explicitCharacter {
                    kind = .cue(0)
                    return
                }
                if base == .character || base == .dualDialogue {
                    kind = .none
                    return
                }
                if base == .dialogue || base == .parenthetical {
                    switch kind {
                    case .cue, .speech:
                        kind = .speech
                        return
                    case .none:
                        break
                    }
                }
                kind = .none
            }

            func upgradedStyle(
                for line: String,
                current: ScreenplayElementStyleDefinition,
                dialogue: ScreenplayElementStyleDefinition?
            ) -> ScreenplayElementStyleDefinition? {
                guard let dialogue else { return nil }
                guard current.baseType == .action || current.baseType == .general else { return nil }
                switch kind {
                case .cue(let blanks):
                    if blanks == 0 {
                        return FountainParser.closesDialogue(line) ? nil : dialogue
                    }
                    if blanks == 1 {
                        return FountainParser.isDialogueStateLine(line, acrossBlank: true) ? dialogue : nil
                    }
                    return nil
                case .speech:
                    if FountainParser.isNarrativeActionSentence(line) { return nil }
                    return FountainParser.closesDialogue(line) ? nil : dialogue
                case .none:
                    return nil
                }
            }
        }

        @discardableResult
        func adoptKnownCharacterNames() -> Bool {
            false
        }

        private func precedingCharacterName(before location: Int) -> String? {
            for paragraph in paragraphCache.snapshots.reversed() {
                if paragraph.utf16Range.location >= location { continue }
                if paragraph.trimmedText.isEmpty { continue }
                switch paragraph.inferredType {
                case .character, .dualDialogue:
                    let name = FountainParser.strippedCharacterCueName(paragraph.trimmedText)
                    return name.isEmpty ? nil : name
                case .sceneHeading:
                    return nil
                default:
                    continue
                }
            }
            return nil
        }

        private func paragraphSnapshots() -> [FountainParagraphSnapshot] {
            if paragraphCache.snapshots.isEmpty {
                let pendingText = textView?.string ?? ""
                if fullParsePending
                    || (pendingText as NSString).length >= FountainParagraphIndex.fullParseUTF16Threshold {
                    return []
                }
                paragraphCache.replaceAll(pendingText)
            }
            cachedParagraphs = paragraphCache.snapshots
            return paragraphCache.snapshots
        }

        private func explicitStyleID(
            for paragraph: FountainParagraphSnapshot
        ) -> String? {
            var attributedStyleID: String?
            if let storage = textView?.textStorage,
               paragraph.utf16Range.length > 0,
               paragraph.utf16Range.location < storage.length {
                attributedStyleID = storage.attribute(
                    .screenplayExplicitElementStyleID,
                    at: paragraph.utf16Range.location,
                    effectiveRange: nil
                ) as? String
            }
            let lookup = activeLookup ?? ScreenplayParagraphAssignmentReconciler.AssignmentLookup(
                assignments: renderingAssignments,
                validStyleIDs: Set(parent.elementStyles.map(\.id)),
                prefixWindow: 2
            )
            return lookup.explicitStyleID(for: paragraph, attributedStyleID: attributedStyleID)
        }

        private func affectedParagraphRange() -> NSRange? {
            guard let textView else { return nil }
            let value = textView.string as NSString
            guard value.length > 0 else { return nil }
            let edit = pendingEditedRange ?? textView.selectedRange()
            let start = min(max(edit.location - 1, 0), value.length - 1)
            let end = min(
                max(edit.location + max(edit.length, 1) + 1, start + 1),
                value.length
            )
            return value.lineRange(
                for: NSRange(location: start, length: max(end - start, 0))
            )
        }

        private func scheduleTextPublication(_ value: String) {
            textPublicationTask?.cancel()
            textPublicationTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled, let self else { return }
                self.publishTextIfNeeded(expected: value)
            }
        }

        private func publishTextIfNeeded(expected: String? = nil) {
            guard let textView else { return }
            let value = textView.string
            if let expected, value != expected { return }
            guard value != lastRepresentedText else { return }
            lastRepresentedText = value
            parent.text = value
        }

        private func scheduleAssignmentSynchronization() {
            assignmentSyncTask?.cancel()
            assignmentSyncTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, let self, !self.chunkRestylePending else { return }
                self.synchronizeAssignmentsFromTextStorage()
            }
        }

        private func paragraphFingerprint(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private func trailingLineBreakLength(in text: String) -> Int {
            if text.hasSuffix("\r\n") { return 2 }
            if text.hasSuffix("\n") || text.hasSuffix("\r") { return 1 }
            return 0
        }
    }
}

/// PingFang has Semibold but no italic. Asking for both traits at once
/// returns Regular, and a synthetic shear makes Chinese strokes look soft.
/// Bold uses a real heavier face. Italic is applied only when the font has one.
enum ScreenplayElementFontFace {
    struct Resolved {
        var font: NSFont
        var syntheticBold: Bool
        var obliqueness: CGFloat?
    }

    static func resolve(_ style: ScreenplayElementStyleDefinition, size: CGFloat) -> Resolved {
        let pointSize = size > 0 ? size : 13
        var font = NSFont(name: style.fontName, size: pointSize)
            ?? NSFont(name: "Songti SC", size: pointSize)
            ?? NSFont(name: "PingFang SC", size: pointSize)
            ?? NSFont(name: "Courier Final Draft", size: pointSize)
            ?? NSFont(name: "Courier", size: pointSize)
            ?? .monospacedSystemFont(ofSize: pointSize, weight: .regular)
        var syntheticBold = false
        if style.isBold {
            let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            if isHeavier(bold, than: font) {
                font = bold
            } else if let heavier = heavierNamedFace(of: font, size: pointSize) {
                font = heavier
            } else {
                syntheticBold = true
            }
        }
        let obliqueness: CGFloat? = nil
        if style.isItalic {
            let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            // Shearing a face that has no italic (PingFang) smears every stroke.
            // Screenplay text has to stay sharp, so only a real italic face is used.
            if hasItalicFace(italic, comparedTo: font) {
                font = italic
            }
        }
        return Resolved(font: font, syntheticBold: syntheticBold, obliqueness: obliqueness)
    }

    private static func isHeavier(_ candidate: NSFont, than base: NSFont) -> Bool {
        guard candidate.fontName != base.fontName else { return false }
        return weight(of: candidate) > weight(of: base) + 0.05
    }

    private static func weight(of font: NSFont) -> CGFloat {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        if let number = traits?[.weight] as? NSNumber { return CGFloat(number.doubleValue) }
        return 0
    }

    private static func hasItalicFace(_ candidate: NSFont, comparedTo base: NSFont) -> Bool {
        if abs(candidate.italicAngle) > 0.5 { return true }
        let name = candidate.fontName
        return name != base.fontName
            && (name.localizedCaseInsensitiveContains("Italic") || name.localizedCaseInsensitiveContains("Oblique"))
    }

    private static func heavierNamedFace(of font: NSFont, size: CGFloat) -> NSFont? {
        let family = font.familyName ?? ""
        let members = NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []
        for hint in ["Semibold", "SemiBold", "Bold", "Demibold", "Medium", "W6", "W5"] {
            for member in members {
                let postscript = member.first as? String ?? ""
                let full = member.count > 1 ? (member[1] as? String ?? "") : ""
                guard postscript.localizedCaseInsensitiveContains(hint) || full.localizedCaseInsensitiveContains(hint) else { continue }
                if let face = NSFont(name: postscript, size: size), isHeavier(face, than: font) {
                    return face
                }
            }
        }
        return nil
    }
}


/// Toolbar element picker. SwiftUI `Menu` in a toolbar does not deliver item
/// clicks on this SDK, so the choice goes through an AppKit menu.
struct ScreenplayElementMenuButton: NSViewRepresentable {
    var title: String
    var styles: [ScreenplayElementStyleDefinition]
    var currentID: String
    var onSelect: (String) -> Void
    var onCustomize: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect, onCustomize: onCustomize)
    }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.open(_:)))
        button.bezelStyle = .recessed
        button.isBordered = false
        button.font = .systemFont(ofSize: 13)
        button.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        button.imagePosition = .imageTrailing
        button.setAccessibilityLabel("当前元素")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.title = title
        context.coordinator.styles = styles
        context.coordinator.currentID = currentID
        context.coordinator.onSelect = onSelect
        context.coordinator.onCustomize = onCustomize
    }

    final class Coordinator: NSObject {
        var styles: [ScreenplayElementStyleDefinition] = []
        var currentID = ""
        var onSelect: (String) -> Void
        var onCustomize: () -> Void

        init(onSelect: @escaping (String) -> Void, onCustomize: @escaping () -> Void) {
            self.onSelect = onSelect
            self.onCustomize = onCustomize
        }

        @objc func open(_ sender: NSButton) {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for style in styles {
                let mark = style.id == currentID ? " ✓" : ""
                let item = NSMenuItem(title: style.displayName + mark, action: #selector(pick(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = style.id
                item.isEnabled = true
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let custom = NSMenuItem(title: "自定义元素…", action: #selector(customize(_:)), keyEquivalent: "")
            custom.target = self
            custom.isEnabled = true
            menu.addItem(custom)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height), in: sender)
        }

        @objc func pick(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? String else { return }
            onSelect(id)
        }

        @objc func customize(_ sender: NSMenuItem) {
            onCustomize()
        }
    }
}
