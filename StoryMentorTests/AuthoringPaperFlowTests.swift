import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

/// Drives the real screenplay page — formal editor, canned stroke, trial
/// paper — in a window, and checks that nothing but an explicit keep ever
/// reaches the formal text.
@MainActor
@Suite(.serialized)
struct AuthoringPaperFlowTests {
    @Test func tryingAnotherVersionReplacesTheTrialEditorAndKeepsFormalText() async throws {
        try await checkTryingAnotherVersion(overlappingPreview: false)
    }

    @Test func tryingAnotherVersionStillWorksAfterAnotherPreviewCloses() async throws {
        try await checkTryingAnotherVersion(overlappingPreview: true)
    }

    private func checkTryingAnotherVersion(overlappingPreview: Bool) async throws {
        let original = "INT. ROOM - DAY\n\n她等待。\n\n他看着窗外。\n\n尾声。"
        let page = try PaperHarness(text: original)
        defer { page.close() }
        await page.waitForPage()
        page.formalController.selectRange((original as NSString).range(of: "她等待。\n\n他看着窗外。"))
        try await page.sendStroke("让他嘴硬", scope: .selection)
        try await page.waitForTrial()

        if overlappingPreview {
            // Another suite can finish its preview while this page is still open.
            let otherPage = try PaperHarness(text: "")
            // Loaded first: its page reads its own store, gone once it closes.
            await otherPage.waitForPage()
            otherPage.close()
            page.window.makeKeyAndOrderFront(nil)
            try #require(CreativePreviewClient.isEnabled, "Closing another preview must not disable this page's canned AI")
        }
        for _ in 0..<3 {
            let oldID = try #require(page.desk.projection?.bufferID)
            let oldPaper = try #require(page.trialPaper)
            // 再试一版 has no button any more; the round still can, for a trial on the paper.
            let session = try #require(page.desk.debugSession)
            session.tryAnother(settings: AISettingsStore())
            await page.waitFor(seconds: 8) {
                page.desk.debugSession?.isSending == false
                    && page.desk.projection != nil
                    && page.desk.projection?.bufferID != oldID
                    && page.trialPaper != nil
                    && page.trialPaper !== oldPaper
                    && page.papers.count == 2
            }
            #expect(page.desk.projection?.bufferID != oldID)
            #expect(page.trialPaper !== oldPaper)
            #expect(page.trialPaper?.string == page.desk.projectionText)
            #expect(page.desk.projectionController.flushEditing() == page.desk.projectionText)
            #expect(page.formalPaper?.string == original)
            #expect(page.project.screenplayText == original)
            #expect(page.desk.debugSession?.hasManualEdits == false)
        }
        #expect(try page.revisionSources() == [.ai, .ai, .ai, .ai])
    }

    @Test func aBeginningStrokeOpensOnThePaperAndLeavesTheFormalTextAlone() async throws {
        let page = try PaperHarness(text: "")
        defer { page.close() }
        try await page.sendStroke("婚礼开始前，她收到一条来自自己的短信", scope: .beginning)
        #expect(page.formalPaper?.string == "", "formal paper changed right after sending: \(page.formalPaper?.string.debugDescription ?? "nil")")

        try await page.waitForTrial()
        page.trace("previewing")
        #expect(page.project.screenplayText.isEmpty, "formal text: \(page.project.screenplayText.debugDescription)")
        #expect(page.formalPaper?.string == "", "formal paper: \(page.formalPaper?.string.debugDescription ?? "nil")")
        #expect(page.trialPaper?.string.hasPrefix("INT. 车站") == true)
        await page.settle(1.2)
        page.trace("1.2s later")
        #expect(page.project.screenplayText.isEmpty)
        #expect(page.trialPaper?.string == page.desk.projectionText)
        // Opening a trial is not an edit: no author revision appears by itself.
        #expect(try page.revisionSources() == [.ai])
        #expect(page.desk.debugSession?.hasManualEdits == false)
        #expect(page.desk.debugSession?.sourceHasChanged == false)
    }

    @Test func keepingATrialWritesOnceAndCommandZTakesItBack() async throws {
        let original = "INT. ROOM - DAY\n\n她等待。\n\nEXT. ROAD - NIGHT\n\n尾声。"
        let page = try PaperHarness(text: original)
        defer { page.close() }
        await page.settle(0.5)
        let caret = (original as NSString).range(of: "等待").location
        page.formalController.selectRange(NSRange(location: caret, length: 0))
        try await page.sendStroke("", scope: .insertion)
        try await page.waitForTrial()
        await page.settle(0.4)
        #expect(page.project.screenplayText == original)
        let trial = try #require(page.trialPaper?.string)
        #expect(trial.contains("林乔\n（不看他）\n我不走。"))
        #expect(trial.hasPrefix("INT. ROOM - DAY\n\n她等待。\n"))
        #expect(trial.hasSuffix("EXT. ROAD - NIGHT\n\n尾声。"))

        #expect(page.currentActions?.isPreviewing == true)
        #expect(page.currentActions?.canKeep == true)
        page.currentActions?.primary()
        await page.waitFor(seconds: 3) { !page.desk.isPreviewing }
        await page.settle(0.4)
        let kept = "INT. ROOM - DAY\n\n她等待。\n\n林乔\n（不看他）\n我不走。\n\nEXT. ROAD - NIGHT\n\n尾声。"
        #expect(page.formalPaper?.string == kept, "formal paper: \(page.formalPaper?.string.debugDescription ?? "nil")")
        #expect(page.project.screenplayText == kept)

        let paper = try #require(page.formalPaper)
        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: paper)
        await page.settle(0.4)
        _ = page.formalController.flushEditing()
        #expect(page.formalPaper?.string == original)
        #expect(page.project.screenplayText == original)
    }

    @Test func settingATrialAsideKeepsItAndLeavesTheFormalTextAlone() async throws {
        let original = "INT. ROOM - DAY\n\n她等待。\n\n他看着窗外。\n\n尾声。"
        let page = try PaperHarness(text: original)
        defer { page.close() }
        await page.settle(0.5)
        let range = (original as NSString).range(of: "她等待。\n\n他看着窗外。")
        page.formalController.selectRange(range)
        await page.settle(0.2)
        try await page.sendStroke("让他嘴硬", scope: .selection)
        try await page.waitForTrial()
        await page.settle(0.3)
        #expect(page.currentActions?.canKeepOnlyHere == true)
        page.currentActions?.dismiss()
        await page.waitFor(seconds: 2) { !page.desk.isPreviewing }
        await page.settle(0.3)
        #expect(page.project.screenplayText == original)
        #expect(page.desk.hasReadyProposal)
        #expect(page.currentActions?.isPreviewing == false)
    }

    @Test func aTrialThatCannotBeSavedStaysOnThePaperWhenSetAside() async throws {
        let page = try PaperHarness(text: "INT. ROOM - DAY\n\n前缀@林乔\n\n尾声。")
        defer { page.close() }
        await page.settle(0.5)
        let original = page.project.screenplayText
        page.formalController.selectRange((original as NSString).range(of: "前缀"))
        await page.settle(0.2)
        try await page.sendStroke("换个说法", scope: .selection)
        try await page.waitForTrial()
        await page.settle(0.3)
        // Emptying the trial would expose @ outside the range, so the round
        // refuses to save it. Setting it aside must not pretend it was saved.
        let window = try #require(page.desk.projection).window(in: page.desk.projectionText)
        page.desk.projectionController.replaceRange(window, with: "")
        await page.settle(0.3)
        page.currentActions?.dismiss()
        await page.settle(0.4)
        #expect(page.desk.isPreviewing)
        #expect(page.trialPaper != nil)
        #expect(!page.desk.hasReadyProposal)
        #expect(page.desk.debugSession?.errorMessage.contains("没有保存") == true,
                "error: \(page.desk.debugSession?.errorMessage ?? "nil")")
        #expect(page.project.screenplayText == original)

        // Writing something keeps the cue where it was; now it sets aside.
        page.desk.projectionController.replaceRange(NSRange(location: window.location, length: 0), with: "后来")
        await page.settle(0.3)
        page.currentActions?.dismiss()
        await page.waitFor(seconds: 2) { !page.desk.isPreviewing }
        #expect(!page.desk.isPreviewing)
        #expect(page.desk.hasReadyProposal)
        #expect(page.desk.debugSession?.candidateDraft == "后来")
        #expect(page.desk.debugSession?.branch?.activeRevision?.source == .author)
        #expect(page.desk.debugSession?.errorMessage.isEmpty == true)
        #expect(page.project.screenplayText == original)
    }

    @Test func elementsChosenOnTheTrialComeBackWhenItIsReopened() async throws {
        let page = try PaperHarness(text: "INT. ROOM - DAY\n\n她等待。\n\n他看着窗外。\n\n尾声。")
        defer { page.close() }
        await page.settle(0.5)
        let original = page.project.screenplayText
        page.formalController.selectRange((original as NSString).range(of: "她等待。\n\n他看着窗外。"))
        await page.settle(0.2)
        try await page.sendStroke("让他嘴硬", scope: .selection)
        try await page.waitForTrial()
        await page.settle(0.3)
        let line = (page.desk.projectionText as NSString).range(of: "她转身离开，门没有关。")
        page.desk.projectionController.selectRange(NSRange(location: line.location + 2, length: 0))
        page.desk.projectionController.applyElement(ScreenplayElementStyleID.transition)
        await page.settle(0.2)
        page.currentActions?.dismiss()
        await page.waitFor(seconds: 2) { !page.desk.isPreviewing }
        #expect(page.desk.hasReadyProposal)
        #expect(page.project.screenplayText == original)
        // Let the set-aside trial finish fading out, so the next paper found is the reopened one.
        await page.waitFor(seconds: 2) { page.trialPaper == nil }

        // The quiet notice's "在纸面上看".
        page.desk.debugOpenTrial?()
        try await page.waitForTrial()
        let trial = page.desk.projectionText
        let index = try #require(PaperHarness.paragraphIndex(of: "她转身离开，门没有关。", in: trial))
        #expect(page.desk.projectionAssignments.contains {
            $0.paragraphIndex == index && $0.elementStyleID == ScreenplayElementStyleID.transition
        }, "trial assignments: \(page.desk.projectionAssignments.map { "\($0.paragraphIndex):\($0.elementStyleID)" })")

        // Keeping the reopened trial writes the element with the text.
        page.currentActions?.primary()
        await page.waitFor(seconds: 3) { !page.desk.isPreviewing }
        await page.settle(0.4)
        let kept = "INT. ROOM - DAY\n\n她等待。（停顿）\n\n她转身离开，门没有关。\n\n尾声。"
        #expect(page.project.screenplayText == kept)
        let keptLine = try #require(PaperHarness.paragraphIndex(of: "她转身离开，门没有关。", in: kept))
        #expect(try page.formalElements()[keptLine] == ScreenplayElementStyleID.transition)
    }

    @Test func keepingOnlyOneChangeCarriesItsElementAndOneUndoTakesBothBack() async throws {
        let page = try PaperHarness(text: "INT. ROOM - DAY\n\n她等待。\n\n林乔\n\n他看着窗外。\n\n尾声。")
        defer { page.close() }
        await page.settle(0.5)
        let original = page.project.screenplayText
        let text = original as NSString
        // The author made 林乔 a character cue on the formal paper.
        page.formalController.selectRange(NSRange(location: text.range(of: "林乔").location, length: 0))
        page.formalController.applyElement(ScreenplayElementStyleID.character)
        await page.settle(0.3)
        _ = page.formalController.flushEditing()
        let cue = try #require(PaperHarness.paragraphIndex(of: "林乔", in: original))
        let before = try page.formalElements()
        #expect(before[cue] == ScreenplayElementStyleID.character)

        page.formalController.selectRange(text.range(of: "她等待。\n\n林乔\n\n他看着窗外。"))
        await page.settle(0.2)
        try await page.sendStroke("让他嘴硬", scope: .selection)
        try await page.waitForTrial()
        await page.settle(0.3)
        let trial = page.desk.projectionText
        #expect(trial.contains("她等待。（停顿）\n\n林乔\n\n她转身离开，门没有关。"))
        // 林乔 is unchanged, so the trial shows the author's formal element.
        let trialCue = try #require(PaperHarness.paragraphIndex(of: "林乔", in: trial))
        #expect(page.desk.projectionAssignments.contains {
            $0.paragraphIndex == trialCue && $0.elementStyleID == ScreenplayElementStyleID.character
        })

        let last = (trial as NSString).range(of: "她转身离开，门没有关。")
        page.desk.projectionController.selectRange(NSRange(location: last.location + 2, length: 0))
        page.desk.projectionController.applyElement(ScreenplayElementStyleID.transition)
        await page.settle(0.2)
        #expect(page.currentActions?.canKeepOnlyHere == true)
        page.currentActions?.keepOnlyHere()
        await page.waitFor(seconds: 3) { !page.desk.isPreviewing }
        await page.settle(0.4)
        let kept = "INT. ROOM - DAY\n\n她等待。\n\n林乔\n\n她转身离开，门没有关。\n\n尾声。"
        #expect(page.project.screenplayText == kept)
        #expect(page.formalPaper?.string == kept)
        let after = try page.formalElements()
        let keptLine = try #require(PaperHarness.paragraphIndex(of: "她转身离开，门没有关。", in: kept))
        #expect(after[keptLine] == ScreenplayElementStyleID.transition, "formal elements: \(after)")
        #expect(after[cue] == ScreenplayElementStyleID.character, "formal elements: \(after)")

        // One ⌘Z takes back the kept text and its element together.
        let paper = try #require(page.formalPaper)
        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: paper)
        await page.settle(0.4)
        _ = page.formalController.flushEditing()
        #expect(page.project.screenplayText == original)
        #expect(try page.formalElements() == before)
    }

    /// After 导入原稿来改 an episode starts empty and is written by 试一笔. The
    /// headings a model writes, in the forms Chinese scripts use, are what
    /// 这一集的场次 lists (not 未建立场景标题), and a click lands on each.
    @Test func headingsWrittenByATrialAreTheEpisodesScenes() async throws {
        let headings = ["**1-1 车站 夜 外**", "第2场 林家客厅 夜 内", "场景3：车站值班室 - 夜 - 内", "内. 雨巷 - 夜"]
        CreativePreviewClient.beginningForTesting = """
        \(headings[0])

        雨很大。林乔把伞递给一个陌生人。

        陌生人
        你不认识我。

        \(headings[1])

        林乔推门进来，浑身是水。

        \(headings[2])

        值班员抬头。

        \(headings[3])

        林乔撑着伞跑过。

        """
        let page = try PaperHarness(text: "")
        defer { page.close() }
        try await page.sendStroke("从车站那场雨写起", scope: .beginning)
        try await page.waitForTrial()
        #expect(page.currentActions?.canKeep == true)
        page.currentActions?.primary()
        await page.waitFor(seconds: 3) { !page.desk.isPreviewing }
        await page.settle(0.4)
        let text = page.project.screenplayText
        #expect(text.hasPrefix("**1-1 车站 夜 外**\n\n雨很大。"), "formal text: \(text.debugDescription)")

        // WritingSidebar shows the same parse, real headings only, and jumps by scene index.
        let scenes = FountainParser.scenes(in: text).filter(\.hasHeading)
        #expect(scenes.map { FountainParser.displaySceneHeading($0.heading) }
                == ["1-1 车站 夜 外", "第2场 林家客厅 夜 内", "场景3：车站值班室 - 夜 - 内", "内. 雨巷 - 夜"])
        for (scene, line) in zip(scenes, headings) {
            let range = try #require(FountainParser.characterRange(forSceneAt: scene.index, in: text))
            #expect(range.location == (text as NSString).range(of: line).location, "\(line)")
        }
    }
}

@MainActor
private final class PaperHarness {
    let container: ModelContainer
    let project: StoryProject
    let desk = AuthoringDesk()
    let formalController: FountainEditorController
    let window: NSWindow
    private(set) var log: [String] = []

    /// Saved window preferences of whoever runs the tests (the 资料 or 节拍板
    /// page) change which fields and papers are on the page. Pin them.
    private static let pinnedDefaults = ["storymentor.planning.mode": ScreenplayPlanningMode.script.rawValue] as [String: Any]
    private var savedDefaults: [String: Any?] = [:]
    private let previewToken: UUID

    init(text: String) throws {
        for (key, value) in Self.pinnedDefaults {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        project = StoryProject(title: "纸面试写测试")
        let episode = StoryEpisode(ordinal: 1, title: "", bodyText: text)
        episode.project = project
        project.episodes = [episode]
        project.activeEpisodeID = episode.id
        project.screenplayText = text
        container.mainContext.insert(project)
        try ProjectPersistenceStore.savePendingChanges(in: container.mainContext)
        // A stroke goes out only once the 作品框架 says what kind of drama this is.
        try #require(WorkFrameStore.shared.save(WorkFrame(genre: "现代都市剧"), for: project.id))
        formalController = FountainEditorController()
        previewToken = CreativePreviewClient.beginTesting()
        let root = MinimalScreenplayDocumentView(project: project, documents: [project], writingSeed: .constant(""),
            onCreateDocument: { nil }, onSelectDocument: { _ in }, onRenameDocument: { _ in },
            desk: desk, editorController: formalController)
            .environment(AISettingsStore())
            .modelContainer(container)
            .frame(width: 1100, height: 820)
        window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 1100, height: 820),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
    }

    /// The 创作 menu as it would read right now. Each call re-evaluates the
    /// page's current state, like the menu bar does when it opens.
    var currentActions: AuthoringActions? { desk.debugActions?() }

    var papers: [ScreenplayPaperTextView] {
        Self.subviews(of: window.contentView).compactMap { $0 as? ScreenplayPaperTextView }
    }
    var formalPaper: ScreenplayPaperTextView? { papers.first { $0.proposalMarks == nil } }
    var trialPaper: ScreenplayPaperTextView? { papers.first { $0.proposalMarks != nil } }

    /// Waits until the page has loaded its document and focused the paper.
    func waitForPage() async {
        await waitFor(seconds: 5) { self.formalPaper != nil && self.window.firstResponder is ScreenplayPaperTextView }
        await settle(0.3)
    }

    /// Sends a 试一笔 through the page's own send path. Its composer is no
    /// longer shown (看一眼 took its place); trials already made stay on the
    /// paper, and these tests are about keeping, setting aside and undoing them.
    func sendStroke(_ text: String, scope: CreativeCaptureScope) async throws {
        await waitForPage()
        desk.debugStroke = .init(text: text, scope: scope)
        trace("sent")
        await settle(0.2)
    }

    func waitForTrial() async throws {
        await waitFor(seconds: 5) { self.desk.isPreviewing && self.trialPaper != nil }
        await settle(0.2)
        trace("waited for trial")
        #expect(desk.isPreviewing)
        #expect(trialPaper != nil)
    }

    /// Explicit elements on the formal paper, by paragraph index.
    func formalElements() throws -> [Int: String] {
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: container.mainContext)
        return Dictionary(state.documentElementAssignments.map { ($0.paragraphIndex, $0.elementStyleID) },
                          uniquingKeysWith: { _, last in last })
    }

    static func paragraphIndex(of line: String, in text: String) -> Int? {
        FountainParser.paragraphs(in: text).first { $0.trimmedText == line }?.index
    }

    func revisionSources() throws -> [CreativeCandidateSource] {
        let store = try LockedBundleStore.project(project.id)
        let branches = try CreativeRevisionStore.list(projectID: project.id, documentID: project.currentDocumentID, store: store)
        return branches.first?.revisions.map(\.source) ?? []
    }

    func composerInput() -> NSView? {
        Self.subviews(of: window.contentView).first {
            ($0 is NSTextView && !($0 is ScreenplayPaperTextView)) || $0 is NSTextField
        }.map { view in
            if let field = view as? NSTextField {
                window.makeFirstResponder(field)
                return field.currentEditor() ?? field
            }
            return view
        }
    }

    // MARK: Accessibility — the same tree VoiceOver reads.

    private func accessibilityNodes() -> [NSObject] {
        var result: [NSObject] = []
        var queue: [Any] = [window.contentView as Any]
        var visited = Set<ObjectIdentifier>()
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard let node = next as? NSObject, visited.insert(ObjectIdentifier(node)).inserted else { continue }
            result.append(node)
            if let children = (node as? NSAccessibilityProtocol)?.accessibilityChildren() { queue.append(contentsOf: children) }
            if let view = node as? NSView { queue.append(contentsOf: view.subviews) }
        }
        return result
    }

    private func label(of node: NSObject) -> String {
        let element = node as? NSAccessibilityProtocol
        return [element?.accessibilityLabel(), element?.accessibilityTitle(),
                element?.accessibilityValue() as? String].compactMap { $0 }.joined(separator: " ")
    }

    func accessibilityLabels() -> [String] {
        accessibilityNodes().map(label(of:)).filter { !$0.isEmpty }
    }

    func accessibilityDump() -> [String] {
        accessibilityNodes().map { node in
            let element = node as? NSAccessibilityProtocol
            return "\(element?.accessibilityRole()?.rawValue ?? "-") [\(String(describing: type(of: node)))] \(label(of: node).prefix(40))"
        }
    }

    func labelExists(_ text: String) -> Bool {
        accessibilityNodes().contains { label(of: $0).contains(text) }
    }

    @discardableResult
    func press(_ title: String) -> Bool {
        for node in accessibilityNodes() {
            let element = node as? NSAccessibilityProtocol
            guard element?.accessibilityRole() == .button,
                  label(of: node).trimmingCharacters(in: .whitespaces) == title else { continue }
            return element?.accessibilityPerformPress() ?? false
        }
        return false
    }

    func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: code)!
    }

    func trace(_ label: String) {
        let line = "\(label): formal=\(formalPaper?.string.debugDescription ?? "nil") model=\(project.screenplayText.debugDescription) responder=\(String(describing: window.firstResponder.map { type(of: $0) })) composing=\(desk.isComposing) previewing=\(desk.isPreviewing) session=[sending=\(desk.debugSession?.isSending == true) manual=\(desk.debugSession?.hasManualEdits == true) stale=\(desk.debugSession?.sourceHasChanged == true) error=\(desk.debugSession?.errorMessage.debugDescription ?? "nil")] ready=\(desk.hasReadyProposal) error=\(desk.showsStrokeError) question=\(desk.hasPendingReply) sinceEdit=\(String(format: "%.2f", Date.now.timeIntervalSince(desk.lastFormalEditAt)))"
        log.append(line)
        print("[paper-harness] " + line)
    }

    func settle(_ seconds: Double = 0.3) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    func waitFor(seconds: Double, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline, !condition() {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func close() {
        for (key, value) in savedDefaults { UserDefaults.standard.set(value, forKey: key) }
        CreativePreviewClient.endTesting(previewToken)
        CreativePreviewClient.beginningForTesting = nil
        WorkFrameStore.shared.forget(project.id)
        window.orderOut(nil)
        window.close()
    }

    static func subviews(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { subviews(of: $0) }
    }
}
