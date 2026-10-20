import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

/// Tab, Return, SmartType and the Elements chooser behave as in Final Draft 13
/// (observed in Final Draft itself; the table is in `ScreenplayKeyFlow`).
@MainActor
struct ScreenplayTypingFlowTests {
    private typealias Position = ScreenplayKeyFlow.Position

    @Test func tabAtTheEndOfAParagraphStartsTheFinalDraftElement() {
        func tab(_ type: FountainElementType) -> ScreenplayKeyFlow.TabAction {
            ScreenplayKeyFlow.tab(Position(baseType: type, isEmpty: false, atEnd: true))
        }
        #expect(tab(.action) == .newParagraph(.action))
        #expect(tab(.sceneHeading) == .newParagraph(.action))
        #expect(tab(.shot) == .newParagraph(.action))
        #expect(tab(.general) == .newParagraph(.general))
        #expect(tab(.transition) == .newParagraph(.sceneHeading))
        #expect(tab(.parenthetical) == .newParagraph(.dialogue))
        #expect(tab(.character) == .newParenthetical)
        #expect(tab(.dialogue) == .newParenthetical)
    }

    @Test func tabOnAnEmptyParagraphChangesItInPlace() {
        func tab(_ type: FountainElementType, emptyParenthetical: Bool = false) -> ScreenplayKeyFlow.TabAction {
            ScreenplayKeyFlow.tab(Position(baseType: type, isEmpty: !emptyParenthetical,
                                           isEmptyParenthetical: emptyParenthetical, atEnd: true))
        }
        #expect(tab(.action) == .change(.character))
        #expect(tab(.character) == .change(.transition))
        #expect(tab(.transition) == .change(.sceneHeading))
        #expect(tab(.sceneHeading) == .change(.action))
        #expect(tab(.shot) == .change(.action))
        #expect(tab(.general) == .change(.general))
        #expect(tab(.dialogue) == .changeToParenthetical)
        #expect(tab(.parenthetical, emptyParenthetical: true) == .leaveParenthetical)
    }

    @Test func tabInTheMiddleDoesNothingAndOtherElementsStillCycle() {
        #expect(ScreenplayKeyFlow.tab(Position(baseType: .action, isEmpty: false, atEnd: false)) == .nothing)
        #expect(ScreenplayKeyFlow.tab(Position(baseType: .dialogue, isEmpty: false, atEnd: false)) == .nothing)
        #expect(ScreenplayKeyFlow.tab(Position(baseType: .note, isEmpty: false, atEnd: true)) == .cycle)
    }

    @Test func returnFollowsFinalDraft() {
        #expect(ScreenplayKeyFlow.returnKey(Position(baseType: .action, isEmpty: true, atEnd: true)) == .chooser)
        #expect(ScreenplayKeyFlow.returnKey(Position(baseType: .character, isEmpty: false, atEnd: true)) == .nextElement)
        #expect(ScreenplayKeyFlow.returnKey(Position(baseType: .dialogue, isEmpty: false, atEnd: false)) == .split)
        #expect(ScreenplayKeyFlow.returnKey(Position(baseType: .parenthetical, isEmpty: false,
                                                     isEmptyParenthetical: true, atEnd: true)) == .leaveParenthetical)
    }

    @Test func hintSaysWhatTabAndReturnDo() {
        let names: (FountainElementType) -> String = { type in
            switch type {
            case .action: "动作"
            case .character: "人物"
            case .parenthetical: "括注"
            case .dialogue: "对白"
            case .transition: "转场"
            case .sceneHeading: "场景标题"
            default: type.rawValue
            }
        }
        func hint(_ position: Position, next: String, smartType: ScreenplaySmartType.Kind? = nil, typed: Bool = false) -> String {
            ScreenplayKeyFlow.hint(position, smartType: smartType, typedSmartType: typed, next: next, name: names)
        }
        #expect(hint(Position(baseType: .action, isEmpty: true, atEnd: true), next: "动作")
                == "[Tab] 人物，[Enter] 选择元素，按住 [Cmd] 显示元素")
        #expect(hint(Position(baseType: .character, isEmpty: true, atEnd: true), next: "对白")
                == "[Tab] 转场，[Enter] 选择元素，按住 [Cmd] 显示元素")
        #expect(hint(Position(baseType: .action, isEmpty: false, atEnd: true), next: "动作")
                == "[Tab] 动作，[Enter] 动作，按住 [Cmd] 显示元素")
        #expect(hint(Position(baseType: .character, isEmpty: false, atEnd: true), next: "对白")
                == "[Tab] 括注，[Enter] 对白，按住 [Cmd] 显示元素")
        #expect(hint(Position(baseType: .action, isEmpty: false, atEnd: false), next: "动作") == "就绪")
        #expect(hint(Position(baseType: .character, isEmpty: false, atEnd: true), next: "对白", smartType: .character, typed: true)
                == "[Tab] 选择人物，[Enter] 选择人物，转到对白，按住 [Cmd] 显示元素")
        #expect(hint(Position(baseType: .sceneHeading, isEmpty: false, atEnd: true), next: "动作", smartType: .location)
                == "[Tab] 选择地点，[Enter] 动作，按住 [Cmd] 显示元素")
    }

    @Test func heldCommandListsTheElementShortcuts() {
        let styles = ScreenplayElementStyleDefinition.defaultStyles
        let command = ScreenplayKeyFlow.heldModifierHint(styles, control: false)
        #expect(command?.hasPrefix("[0] 常规 [1] 场景标题 [2] 动作 [3] 人物 [4] 括注 [5] 对白 [6] 转场 [7] 镜头") == true)
        #expect(command?.hasSuffix("按住 [Cmd+Control] 显示更多元素") == true)
        #expect(ScreenplayKeyFlow.heldModifierHint(styles, control: true) == "[0] 梗概 [4] 注释")
    }

    @Test func noteAndSummaryMoveToFinalDraftShortcutsOnce() {
        var old = ScreenplayElementStyleDefinition.defaultStyles
        let note = old.firstIndex { $0.id == ScreenplayElementStyleID.note }!
        let synopsis = old.firstIndex { $0.id == ScreenplayElementStyleID.synopsis }!
        old[note].shortcutKey = "0"
        old[synopsis].shortcutKey = ""
        let migrated = ScreenplayElementStyleDefinition.migratingToFinalDraftOutlineShortcuts(old)
        #expect(migrated[note].shortcutKey == "4" && migrated[note].shortcutUsesControl)
        #expect(migrated[synopsis].shortcutKey == "0" && migrated[synopsis].shortcutUsesControl)
        // An author's own choice stays.
        var custom = old
        custom[note].shortcutKey = "9"
        #expect(ScreenplayElementStyleDefinition.migratingToFinalDraftOutlineShortcuts(custom)[note].shortcutKey == "9")
    }

    @Test func capitalisesLikeFinalDraft() {
        #expect(ScreenplayKeyFlow.capitalizesLetter(in: .action, after: ""))
        #expect(ScreenplayKeyFlow.capitalizesLetter(in: .dialogue, after: "Hello. "))
        #expect(ScreenplayKeyFlow.capitalizesLetter(in: .general, after: "Really? "))
        #expect(!ScreenplayKeyFlow.capitalizesLetter(in: .action, after: "Hello "))
        #expect(!ScreenplayKeyFlow.capitalizesLetter(in: .parenthetical, after: "("))
        #expect(ScreenplayKeyFlow.capitalizesLetter(in: .parenthetical, after: "(ext. "))
        #expect(!ScreenplayKeyFlow.capitalizesLetter(in: .character, after: ""))
    }

    @Test func smartTypeKnowsWhatTheCaretCompletes() throws {
        let cue = ScreenplaySmartType.context(baseType: .character, line: "张")
        #expect(cue == .init(kind: .character, tokenStart: 0, typed: "张"))
        let ext = ScreenplaySmartType.context(baseType: .character, line: "BOB (V")
        #expect(ext == .init(kind: .characterExtension, tokenStart: 4, typed: "(V"))
        #expect(ScreenplaySmartType.context(baseType: .character, line: "BOB (V.O.)") == nil)
        #expect(ScreenplaySmartType.context(baseType: .sceneHeading, line: "I")?.kind == .sceneIntro)
        #expect(ScreenplaySmartType.context(baseType: .sceneHeading, line: "EXT. K") == .init(kind: .location, tokenStart: 5, typed: "K"))
        #expect(ScreenplaySmartType.context(baseType: .sceneHeading, line: "INT. KITCHEN - D")
                == .init(kind: .timeOfDay, tokenStart: 15, typed: "D"))
        #expect(ScreenplaySmartType.context(baseType: .sceneHeading, line: "内. 厨房 - 夜")?.kind == .timeOfDay)
        // A Chinese heading without an intro gets no list.
        let chinese = try #require(ScreenplaySmartType.context(baseType: .sceneHeading, line: "夜，符纸铺后灶"))
        #expect(ScreenplaySmartType.candidates(for: chinese, lists: .init()).isEmpty)
        #expect(ScreenplaySmartType.context(baseType: .transition, line: "CU")?.kind == .transition)
        #expect(ScreenplaySmartType.context(baseType: .action, line: "张") == nil)
        #expect(ScreenplaySmartType.location(inHeading: "EXT. KITCHEN - DAY") == "KITCHEN")
        #expect(ScreenplaySmartType.location(inHeading: "内. 厨房 - 夜") == "厨房")
    }

    @Test func smartTypeListsMatchFinalDraft() {
        var lists = ScreenplaySmartType.Lists()
        lists.characters = ["张三XYZ", "BOB", "张三"]
        func candidates(_ kind: ScreenplaySmartType.Kind, _ typed: String) -> [String] {
            ScreenplaySmartType.candidates(for: .init(kind: kind, tokenStart: 0, typed: typed), lists: lists)
        }
        #expect(candidates(.character, "") == ["BOB", "张三", "张三XYZ"])
        #expect(candidates(.character, "张") == ["张三", "张三XYZ"])
        #expect(candidates(.character, "b") == ["BOB"])
        #expect(candidates(.sceneIntro, "I") == ["INT", "I/E"])
        #expect(candidates(.sceneIntro, "内") == ["内", "内/外"])
        #expect(Array(candidates(.timeOfDay, "").prefix(3)) == ["DAY", "NIGHT", "AFTERNOON"])
        #expect(candidates(.timeOfDay, "夜") == ["夜"])
        #expect(Array(candidates(.transition, "").prefix(3)) == ["CUT TO:", "FADE IN:", "FADE OUT."])
        #expect(candidates(.transition, "切") == ["切至：", "切回：", "切至黑场。"])
        #expect(candidates(.characterExtension, "(V") == ["(V.O.)"])
        #expect(candidates(.characterExtension, "（画") == ["（画外音）", "（画外）"])
        lists.prefersCJK = true
        #expect(Array(candidates(.sceneIntro, "")) == ["内", "外", "内/外", "INT", "EXT", "I/E"])
        #expect(ScreenplaySmartType.insertion(for: "INT", kind: .sceneIntro, viaTab: true) == "INT. ")
        #expect(ScreenplaySmartType.insertion(for: "KITCHEN", kind: .location, viaTab: true) == "KITCHEN - ")
        #expect(ScreenplaySmartType.insertion(for: "KITCHEN", kind: .location, viaTab: false) == "KITCHEN")
        #expect(ScreenplaySmartType.chainedKind(after: .sceneIntro, viaTab: true) == .location)
        #expect(ScreenplaySmartType.chainedKind(after: .location, viaTab: true) == .timeOfDay)
        #expect(ScreenplaySmartType.chainedKind(after: .character, viaTab: true) == nil)
        #expect(ScreenplaySmartType.cleanedStoredNames(["张", "张三", "李"], documentNames: ["张三"]) == ["张三", "李"])
    }

    /// The whole flow on the real page: type a scene the way Final Draft is used.
    @Test func typingAScene() async throws {
        let page = try ScreenplayPageHarness(text: "", mode: .script, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let paper = try #require(page.paper)
        let coordinator = try #require(page.editorCoordinator)
        let editor = try #require(page.session?.editor)
        page.window.makeKeyAndOrderFront(nil)
        await page.waitFor { page.window.isKeyWindow }
        page.window.makeFirstResponder(paper)
        await page.settle(0.3)

        func type(_ text: String) async {
            for character in text {
                paper.insertText(String(character), replacementRange: paper.selectedRange())
            }
            await page.settle(0.05)
        }
        func key(_ selector: Selector) async {
            paper.doCommand(by: selector)
            await page.settle(0.1)
        }
        func lines() -> [String] { paper.string.components(separatedBy: "\n") }
        func state() -> Comment {
            Comment(rawValue: "\(editor.currentElementID) hint=\(editor.inputHint) lines=\(lines()) list=\(coordinator.smartTypeSuggestions)")
        }
        let tab = #selector(NSResponder.insertTab(_:))
        let newline = #selector(NSResponder.insertNewline(_:))

        #expect(editor.inputHint == "[Tab] 人物，[Enter] 选择元素，按住 [Cmd] 显示元素", state())
        let commandOne = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: page.window.windowNumber, context: nil,
            characters: "1", charactersIgnoringModifiers: "1", isARepeat: false, keyCode: 18))
        _ = paper.performKeyEquivalent(with: commandOne)
        #expect(editor.currentElementID == ScreenplayElementStyleID.sceneHeading, state())

        // Intro, location and time of day, each from SmartType.
        await type("内")
        #expect(coordinator.highlightedSmartTypeSuggestion == "内", state())
        await key(tab)
        #expect(lines()[0] == "内. ", state())
        await type("厨房 - 夜")
        #expect(coordinator.highlightedSmartTypeSuggestion == "夜", state())
        await key(newline)
        #expect(lines()[0] == "内. 厨房 - 夜", state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.action, state())

        await type("她等着。")
        #expect(editor.inputHint == "[Tab] 动作，[Enter] 动作，按住 [Cmd] 显示元素", state())
        await key(tab)
        #expect(lines().count == 3, state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.action, state())
        await key(tab)
        #expect(editor.currentElementID == ScreenplayElementStyleID.character, state())
        await type("张三")
        await key(newline)
        #expect(editor.currentElementID == ScreenplayElementStyleID.dialogue, state())
        await type("你好。")
        await key(newline)
        #expect(editor.currentElementID == ScreenplayElementStyleID.action, state())

        // A name already in the episode: Return takes it and goes to dialogue.
        await key(tab)
        await type("张")
        #expect(coordinator.smartTypeSuggestions == ["张三"], state())
        #expect(paper.ghostSuffix == "三", state())
        await key(newline)
        #expect(lines()[lines().count - 2] == "张三", state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.dialogue, state())

        // Space types a space; it never takes a suggestion.
        await type("嗯。")
        await key(newline)
        await key(tab)
        await type("张 ")
        #expect(lines().last == "张 ", state())
        #expect(coordinator.smartTypeSuggestions.isEmpty, state())
        paper.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        paper.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        await page.settle(0.05)
        #expect(coordinator.smartTypeSuggestions == ["张三"], state())
        await key(#selector(NSResponder.cancelOperation(_:)))
        #expect(coordinator.smartTypeSuggestions.isEmpty, state())
        #expect(paper.ghostSuffix.isEmpty, state())
        await type("李四")
        await key(newline)
        await type("再见。")

        // Tab after dialogue: a parenthetical with the caret inside its brackets.
        await key(tab)
        #expect(lines().last == "（）", state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.parenthetical, state())
        await type("轻声")
        #expect(lines().last == "（轻声）", state())
        await key(newline)
        #expect(lines()[lines().count - 2] == "（轻声）", state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.dialogue, state())
        await type("走吧。")
        await key(newline)

        // Return on an empty line: the Elements chooser; T picks Transition.
        await key(newline)
        #expect(coordinator.isChoosingElement, state())
        let letterT = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: page.window.windowNumber, context: nil,
            characters: "t", charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 17))
        paper.keyDown(with: letterT)
        await page.settle(0.1)
        #expect(!coordinator.isChoosingElement, state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.transition, state())
        #expect(lines().last == "", state())

        await type("切")
        #expect(coordinator.highlightedSmartTypeSuggestion == "切至：", state())
        await key(newline)
        #expect(lines()[lines().count - 2] == "切至：", state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.sceneHeading, state())

        // Tab in the middle of a line does nothing.
        let before = paper.string
        let middle = (paper.string as NSString).range(of: "她等").location + 1
        paper.setSelectedRange(NSRange(location: middle, length: 0))
        await page.settle(0.1)
        #expect(editor.inputHint == "就绪", state())
        await key(tab)
        #expect(paper.string == before, state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.action, state())

        // Return in the middle splits the line; both halves keep the element.
        await key(newline)
        #expect(paper.string.contains("她\n等着。"), state())
        #expect(editor.currentElementID == ScreenplayElementStyleID.action, state())
    }

    @Test func latinTextIsCapitalisedAndCuesAreUppercase() async throws {
        let page = try ScreenplayPageHarness(text: "", mode: .script, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let paper = try #require(page.paper)
        page.window.makeKeyAndOrderFront(nil)
        await page.waitFor { page.window.isKeyWindow }
        page.window.makeFirstResponder(paper)
        await page.settle(0.3)
        for character in "she waits. then she goes" {
            paper.insertText(String(character), replacementRange: paper.selectedRange())
        }
        #expect(paper.string == "She waits. Then she goes")
        paper.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        paper.doCommand(by: #selector(NSResponder.insertTab(_:)))
        for character in "bob" {
            paper.insertText(String(character), replacementRange: paper.selectedRange())
        }
        #expect(paper.string.hasSuffix("\nBOB"))
    }

    /// The input method owns marked text: the list closes while pinyin is
    /// being composed, Tab and Return go to the input method, and the list
    /// comes back once the character is committed.
    @Test func pinyinCompositionKeepsTheListOutOfTheWay() throws {
        let text = "张三\n你好。\n\n"
        let fixture = TypingFixture(text: text)
        let end = (text as NSString).length
        fixture.view.setSelectedRange(NSRange(location: end, length: 0))
        fixture.coordinator.updateCurrentElement()
        fixture.coordinator.applyElement(ScreenplayElementStyleID.character)
        fixture.view.insertText("张", replacementRange: fixture.view.selectedRange())
        #expect(fixture.coordinator.smartTypeSuggestions == ["张三"])
        #expect(fixture.view.ghostSuffix == "三")

        fixture.view.setMarkedText("san", selectedRange: NSRange(location: 3, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(fixture.view.hasMarkedText())
        #expect(fixture.coordinator.smartTypeSuggestions.isEmpty)
        #expect(fixture.view.ghostSuffix.isEmpty)
        let composing = fixture.view.string
        #expect(!fixture.coordinator.textView(fixture.view, doCommandBy: #selector(NSResponder.insertTab(_:))))
        #expect(!fixture.coordinator.textView(fixture.view, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(fixture.view.string == composing)

        fixture.view.insertText("三", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!fixture.view.hasMarkedText())
        #expect(fixture.view.string.hasSuffix("\n张三"))
        #expect(fixture.coordinator.smartTypeSuggestions == ["张三"])
        fixture.coordinator.dismissPicker()
        fixture.coordinator.cancelDeferredWork()
    }

    /// Each key is one undo step: the "（）" a Tab adds, and a taken suggestion.
    @Test func tabAndSuggestionsUndoInOneStep() throws {
        let text = "张三\n你好。"
        let fixture = TypingFixture(text: text)
        fixture.view.allowsUndo = true
        let undo = fixture.coordinator.screenplayUndoManager
        undo.groupsByEvent = false
        let end = (text as NSString).length
        fixture.view.setSelectedRange(NSRange(location: end, length: 0))
        fixture.coordinator.updateCurrentElement()
        #expect(fixture.controller.currentElementID == ScreenplayElementStyleID.dialogue)
        fixture.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(fixture.view.string == text + "\n（）")
        #expect(fixture.controller.currentElementID == ScreenplayElementStyleID.parenthetical)
        undo.undo()
        #expect(fixture.view.string == text)

        fixture.view.setSelectedRange(NSRange(location: end, length: 0))
        fixture.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        fixture.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        fixture.view.breakUndoCoalescing()
        undo.beginUndoGrouping()
        fixture.view.insertText("张", replacementRange: fixture.view.selectedRange())
        undo.endUndoGrouping()
        #expect(fixture.coordinator.smartTypeSuggestions == ["张三"])
        fixture.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(fixture.view.string.hasSuffix("\n张三"))
        undo.undo()
        #expect(fixture.view.string.hasSuffix("\n张"))
        fixture.coordinator.dismissPicker()
        fixture.coordinator.cancelDeferredWork()
    }

    @Test func finalDraftExportListsTheScriptsNamesAndPlaces() {
        var options = ScreenplayDocumentOptions()
        options.smartTypeEntries["characters"] = ["BO", "ALICE"]
        let xml = FinalDraftXMLExporter.xml(
            title: "样张",
            screenplayText: "INT. KITCHEN - DAY\n\nShe waits.\n\nBOB\nHello.\n\n内. 厨房 - 夜\n\n张三\n你好。\n",
            options: options)
        #expect(xml.contains("<Character>BOB</Character>"))
        #expect(xml.contains("<Character>张三</Character>"))
        #expect(xml.contains("<Character>ALICE</Character>"))
        #expect(!xml.contains("<Character>BO</Character>"))
        #expect(xml.contains("<Location>KITCHEN</Location>"))
        #expect(xml.contains("<Location>厨房</Location>"))
    }

    /// Return in a long episode follows the edit; it must not reparse it all.
    @Test func returnInALongEpisodeDoesNotReparseIt() throws {
        let text = String(repeating: "内. 厨房 - 夜\n\n她等着。\n\n张三\n你好。\n\n", count: 120)
        #expect((text as NSString).length > FountainParagraphIndex.fullParseUTF16Threshold)
        let fixture = TypingFixture(text: text)
        let caret = NSMaxRange((text as NSString).range(of: "她等着。"))
        fixture.view.setSelectedRange(NSRange(location: caret, length: 0))
        fixture.coordinator.updateCurrentElement()
        let parses = fixture.coordinator.paragraphCache.fullParseCount
        fixture.view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        fixture.view.doCommand(by: #selector(NSResponder.insertTab(_:)))
        #expect(fixture.coordinator.paragraphCache.fullParseCount == parses)
        #expect(fixture.controller.currentElementID == ScreenplayElementStyleID.character)
        fixture.coordinator.cancelDeferredWork()
    }
}

@MainActor
private final class TypingFixture {
    final class State {
        var text: String
        var assignments: [ScreenplayParagraphElementAssignment] = []
        var cursor = FountainCursorContext.action
        init(text: String) { self.text = text }
    }
    let state: State
    let controller = FountainEditorController()
    let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
    let coordinator: FountainTextEditor.Coordinator

    init(text: String) {
        let state = State(text: text)
        self.state = state
        let editor = FountainTextEditor(
            text: Binding(get: { state.text }, set: { state.text = $0 }),
            paragraphAssignments: Binding(get: { state.assignments }, set: { state.assignments = $0 }),
            cursorContext: Binding(get: { state.cursor }, set: { state.cursor = $0 }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
            controller: controller, focusSceneIndex: 0)
        coordinator = editor.makeCoordinator()
        coordinator.textView = view
        view.string = text
        view.delegate = coordinator
        coordinator.attach(to: view)
        coordinator.lastRepresentedText = text
        coordinator.paragraphCache.replaceAll(text)
        coordinator.applyStyles(allowChunk: false)
    }
}
