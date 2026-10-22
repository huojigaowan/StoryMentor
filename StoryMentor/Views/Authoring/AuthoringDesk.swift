import Foundation
import Observation

/// Presentation state for writing and trying on one sheet of paper. Durable
/// candidate history stays in `CreativeRevisionSession`; this object only
/// knows what the author is looking at right now.
@MainActor
@Observable
final class AuthoringDesk {
    /// The stroke composer at the foot of the page.
    var isComposing = false
    var composerScope: CreativeCaptureScope = .insertion {
        didSet {
            removeUnsupportedQuickAction()
            if let kind = composerScope.writingKind, !composerReach.fits(kind) { composerReach = .exchange }
        }
    }
    var composerText = ""
    var composerStopAt = ""
    /// 一个来回, 首尾帧 or 写完本集.
    var composerReach = CreativeWritingGoal.Reach.exchange
    var composerPreservations = ""
    var composerIsBold = false
    private var composerQuickAction: CreativeQuickAction?
    private var quickActionText = ""

    /// The proposal buffer replacing the formal paper on screen. The formal
    /// editor stays mounted underneath with its selection and undo history.
    private(set) var projection: ProposalProjection?
    var projectionText = ""
    var projectionAssignments: [ScreenplayParagraphElementAssignment] = []
    var projectionCursor = FountainCursorContext.action
    private(set) var projectionController = FountainEditorController()

    /// A finished stroke the author has not opened yet.
    var hasReadyProposal = false
    /// This window asked for the stroke and is waiting for it.
    var awaitsStroke = false
    /// The last stroke failed; its reason stays until the author dismisses it.
    var showsStrokeError = false
    /// The model answered with a question instead of a draft.
    var hasPendingReply = false
    var showsReply = false
    private(set) var notice = ""

    /// Setting this trial aside failed once; its reason is still showing.
    @ObservationIgnored var setAsideFailed = false
    @ObservationIgnored var lastFormalEditAt = Date.distantPast
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var captureTask: Task<Void, Never>?

    var isPreviewing: Bool { projection != nil }

    #if DEBUG
    /// Lets UI harness tests read the round behind the page. Not used by the app.
    @ObservationIgnored weak var debugSession: CreativeRevisionSession?
    /// The page's own 创作 menu actions, re-evaluated on each call the way
    /// the menu bar evaluates them when it opens. For UI harness tests.
    @ObservationIgnored var debugActions: (() -> AuthoringActions)?
    /// The quiet notice's "在纸面上看". For UI harness tests.
    @ObservationIgnored var debugOpenTrial: (() -> Void)?
    /// A 试一笔 to send the way its composer did, before 看一眼 took its
    /// place: only so harness tests can put a trial on the paper. The page
    /// sends it when this changes.
    var debugStroke: DebugStroke?

    struct DebugStroke: Equatable {
        let id = UUID()
        let text: String
        let scope: CreativeCaptureScope
    }
    #endif

    func open(_ projection: ProposalProjection, text: String,
              assignments: [ScreenplayParagraphElementAssignment]) {
        projectionController = FountainEditorController()
        projectionText = text
        projectionAssignments = assignments
        projectionCursor = .action
        self.projection = projection
        hasReadyProposal = false
        isComposing = false
        setAsideFailed = false
    }

    func closeProjection() {
        captureTask?.cancel()
        captureTask = nil
        projection = nil
        projectionText = ""
        projectionAssignments = []
        showsReply = false
    }

    /// Element choices on the trial paper have no text event of their own.
    /// Read the paper back once the author pauses and the editor's deferred
    /// work (text publication, assignment sync) has settled. Keeping, setting
    /// aside and leaving read it back immediately instead.
    func scheduleCapture(_ capture: @escaping @MainActor () -> Void) {
        captureTask?.cancel()
        captureTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1_200))
            guard !Task.isCancelled, self?.projection != nil else { return }
            capture()
        }
    }

    func clearComposer() {
        composerText = ""
        composerStopAt = ""
        composerReach = .exchange
        composerPreservations = ""
        composerIsBold = false
        composerQuickAction = nil
        quickActionText = ""
    }

    /// An unchanged preset can be swapped without stacking contradictory asks.
    /// Anything the author has edited belongs to them and stays in the field.
    func useQuickAction(_ action: CreativeQuickAction) {
        guard action.supports(composerScope) else { return }
        if composerQuickAction == action,
           !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
        let authorText = removingUnchangedQuickAction(from: composerText)
        quickActionText = action.instruction
        composerQuickAction = action
        composerText = authorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? quickActionText : quickActionText + "\n\n" + authorText
    }

    private func removeUnsupportedQuickAction() {
        guard let action = composerQuickAction, !action.supports(composerScope) else { return }
        composerText = removingUnchangedQuickAction(from: composerText)
        composerQuickAction = nil
        quickActionText = ""
    }

    private func removingUnchangedQuickAction(from text: String) -> String {
        guard !quickActionText.isEmpty else { return text }
        if text == quickActionText { return "" }
        let prefix = quickActionText + "\n\n"
        return text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text
    }

    func reset() {
        closeProjection()
        isComposing = false
        hasReadyProposal = false
        awaitsStroke = false
        showsStrokeError = false
        hasPendingReply = false
        noticeTask?.cancel()
        notice = ""
    }

    /// A short line that fades by itself. It never takes focus.
    func flash(_ message: String, seconds: Double = 2.6) {
        noticeTask?.cancel()
        notice = message
        noticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notice = ""
        }
    }
}

extension CreativeCaptureScope {
    /// What the author is about to do, in their words.
    var strokeTitle: String {
        switch self {
        case .selection: "改所选"
        case .scene: "改这一场"
        case .document: "改整集"
        case .beginning: "起戏"
        case .continuation: "接着写"
        case .insertion: "在这里试一笔"
        }
    }

    var strokeSymbol: String {
        switch self {
        case .selection: "selection.pin.in.out"
        case .scene: "film"
        case .document: "doc.text"
        case .beginning: "sparkle"
        case .continuation: "text.append"
        case .insertion: "text.insert"
        }
    }

    var strokePlaceholder: String {
        switch self {
        case .selection, .scene, .document: "想怎么改？比如：这句太懂事了，让他嘴硬"
        case .beginning: "一个画面、一句对白，或一个人的困境"
        case .continuation: "下一笔发生什么？可以留空"
        case .insertion: "这里缺什么？可以留空——默认一个动作及回应"
        }
    }

    var acceptsStopAt: Bool { writingKind != nil }
}
