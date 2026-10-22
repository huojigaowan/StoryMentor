import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayElementEditingTests {
    @Test func pingFangBoldItalicDoesNotCollapseToRegular() {
        var style = ScreenplayElementStyleDefinition.defaultStyles.first { $0.id == ScreenplayElementStyleID.action }!
        style.fontName = "PingFang SC"
        style.isBold = true
        style.isItalic = true
        let face = ScreenplayElementFontFace.resolve(style, size: 13)
        #expect(face.font.fontName != "PingFangSC-Regular")
        #expect(face.obliqueness == nil)
        #expect(face.syntheticBold == false)
    }

    @Test func deletedElementIsGlobalAndCannotBeRestored() {
        let name = "storymentor.element-catalog.test"
        let suite = UserDefaults(suiteName: name)!
        suite.removePersistentDomain(forName: name)
        let previous = ScreenplayElementCatalog.storage
        ScreenplayElementCatalog.storage = suite
        defer {
            ScreenplayElementCatalog.storage = previous
            suite.removePersistentDomain(forName: name)
        }
        var styles = ScreenplayElementStyleDefinition.defaultStyles
        let removed = styles.removeLast()
        ScreenplayElementCatalog.replace(styles)
        ScreenplayElementCatalog.removeForever(removed.id)
        ScreenplayElementCatalog.replace(ScreenplayElementStyleDefinition.defaultStyles)
        ScreenplayElementCatalog.adoptIfNeeded(ScreenplayElementStyleDefinition.defaultStyles)
        #expect(ScreenplayElementCatalog.styles().contains { $0.id == removed.id } == false)
    }

    @Test func savingDoesNotRestoreADeletedElement() {
        let lyrics = ScreenplayElementStyleID.lyrics
        let styles = ScreenplayElementStyleDefinition.defaultStyles.filter { $0.id != lyrics }
        let saved = ScreenplayElementStyleEditingPolicy.prepare(
            styles,
            fallbackStyles: ScreenplayElementStyleDefinition.defaultStyles,
            restoreMissingBuiltIns: false)
        #expect(saved.contains { $0.id == lyrics } == false)
        #expect(saved.contains { $0.id == ScreenplayElementStyleID.action })
    }

    @Test func toolbarFormatChangesTheCaretParagraphRepeatedlyWithoutMovingIt() throws {
        let fixture = ElementEditorFixture(text: "第一行动作。\n中间这一行。\n最后一行动作。")
        let paragraphs = fixture.coordinator.paragraphCache.snapshots
        let middle = try #require(paragraphs.first { $0.index == 1 })
        let selection = NSRange(location: middle.utf16Range.location + 2, length: 0)
        fixture.view.setSelectedRange(selection)
        let original = fixture.state.text
        let originalLayout = try #require(fixture.view.textStorage?.attribute(.paragraphStyle, at: middle.utf16Range.location, effectiveRange: nil) as? NSParagraphStyle)
        let firstID = fixture.state.assignments.first?.id
        let lastID = fixture.state.assignments.last?.id
        for target in [ScreenplayElementStyleID.character, ScreenplayElementStyleID.dialogue, ScreenplayElementStyleID.parenthetical, ScreenplayElementStyleID.action] {
            fixture.coordinator.applyElement(target)
            #expect(fixture.state.assignments.first?.id == firstID)
            #expect(fixture.state.assignments.last?.id == lastID)
            #expect(fixture.state.assignments.first { $0.paragraphIndex == 1 }?.elementStyleID == target)
            #expect(fixture.paintedStyle(at: middle.utf16Range.location) == target)
            let layout = fixture.view.textStorage?.attribute(.paragraphStyle, at: middle.utf16Range.location, effectiveRange: nil) as? NSParagraphStyle
            if target == ScreenplayElementStyleID.character { #expect((layout?.headIndent ?? 0) > originalLayout.headIndent) }
            if target == ScreenplayElementStyleID.action { #expect(layout?.headIndent == originalLayout.headIndent) }
            #expect(fixture.state.cursor.elementID == target)
            #expect(fixture.controller.currentElementID == target)
            #expect(fixture.view.selectedRange() == selection)
            #expect(fixture.view.string == original)
            #expect(fixture.paintedStyle(at: paragraphs[0].utf16Range.location) == ScreenplayElementStyleID.action)
            #expect(fixture.paintedStyle(at: paragraphs[2].utf16Range.location) == ScreenplayElementStyleID.action)
        }
    }

    @Test func editingAnExistingMiddleAssignmentInPlaceRefreshesItsPaintedStyle() throws {
        let fixture = ElementEditorFixture(text: "第一行。\n中间行。\n末行。")
        let paragraph = fixture.coordinator.paragraphCache.snapshots[1]
        let originalIDs = fixture.state.assignments.map(\.id)
        fixture.state.assignments[1].elementStyleID = ScreenplayElementStyleID.dialogue
        fixture.coordinator.applyStyles(in: paragraph.utf16Range)
        #expect(fixture.state.assignments.map(\.id) == originalIDs)
        #expect(fixture.paintedStyle(at: paragraph.utf16Range.location) == ScreenplayElementStyleID.dialogue)
    }

    @Test func choosingAnElementAtTheTrailingEmptyLineUpdatesTheToolbarAndTypingStyle() throws {
        let fixture = ElementEditorFixture(text: "保留前一行。\n")
        fixture.view.setSelectedRange(NSRange(location: fixture.view.string.utf16.count, length: 0))
        fixture.coordinator.applyElement(ScreenplayElementStyleID.character)
        #expect(fixture.state.cursor.elementID == ScreenplayElementStyleID.character)
        #expect(fixture.controller.currentElementID == ScreenplayElementStyleID.character)
        let key = NSAttributedString.Key("StoryMentor.ScreenplayElementStyleID")
        #expect(fixture.view.typingAttributes[key] as? String == ScreenplayElementStyleID.character)
        #expect(fixture.paintedStyle(at: 0) == ScreenplayElementStyleID.action)
    }

    /// 角色改名、全部替换：几处替换是一次编辑、一次撤销。只换名字那几个字，人物行的手动指定跟着新名字走，
    /// 没有指定的段落不会沾上第一段的元素指定。
    @Test func severalReplacementsAreOneUndoAndKeepEachParagraphsAssignment() throws {
        let text = "内. 房间 - 夜\n\n林岚\n你好。\n\n林岚\n再见。"
        let assignments = [
            ScreenplayParagraphElementAssignment(paragraphIndex: 0, elementStyleID: ScreenplayElementStyleID.sceneHeading,
                                                 textFingerprint: "内. 房间 - 夜"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 2, elementStyleID: ScreenplayElementStyleID.character,
                                                 textFingerprint: "林岚"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 5, elementStyleID: ScreenplayElementStyleID.character,
                                                 textFingerprint: "林岚")
        ]
        let fixture = ElementEditorFixture(text: text, assignments: assignments)
        let value = text as NSString
        let first = value.range(of: "林岚")
        let second = value.range(of: "林岚", range: NSRange(location: NSMaxRange(first), length: value.length - NSMaxRange(first)))
        let edits = [first, second].map { ScreenplayTextReplacement(range: $0, replacement: "林溪") }
        #expect(fixture.coordinator.replace(edits, actionName: "角色改名"))
        #expect(fixture.view.string == "内. 房间 - 夜\n\n林溪\n你好。\n\n林溪\n再见。")
        let byIndex = Dictionary(fixture.state.assignments.map { ($0.paragraphIndex, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byIndex[2]?.elementStyleID == ScreenplayElementStyleID.character)
        #expect(byIndex[2]?.textFingerprint == "林溪")
        #expect(byIndex[5]?.elementStyleID == ScreenplayElementStyleID.character)
        #expect(byIndex[3] == nil)
        #expect(byIndex[6] == nil)
        #expect(fixture.coordinator.screenplayUndoManager.undoActionName == "角色改名")
        fixture.coordinator.screenplayUndoManager.undo()
        #expect(fixture.view.string == text)
    }

    @Test func overlappingReplacementsAreRefusedWithoutTouchingTheText() {
        let fixture = ElementEditorFixture(text: "第一行。\n第二行。")
        let edits = [ScreenplayTextReplacement(range: NSRange(location: 0, length: 3), replacement: "甲"),
                     ScreenplayTextReplacement(range: NSRange(location: 2, length: 2), replacement: "乙")]
        #expect(!fixture.coordinator.replace(edits, actionName: "替换"))
        #expect(fixture.view.string == "第一行。\n第二行。")
    }

    @Test func replacingTheWholeDocumentOnlyRewritesTheChangedStretch() throws {
        let text = "内. 房间 - 夜\n\n她坐下。\n\n他走了。"
        let heading = ScreenplayParagraphElementAssignment(paragraphIndex: 0, elementStyleID: ScreenplayElementStyleID.sceneHeading,
                                                           textFingerprint: "内. 房间 - 夜")
        let fixture = ElementEditorFixture(text: text, assignments: [heading])
        let changed = "内. 房间 - 夜\n\n她站起来。\n\n他走了。"
        let edit = try #require(ScreenplayTextReplacement.difference(from: text, to: changed))
        #expect(fixture.coordinator.replace([edit], actionName: "拒绝更改"))
        #expect(fixture.view.string == changed)
        // 只有作者原来那条场景标题的指定，改动的段落没有沾上它。
        #expect(fixture.state.assignments.map(\.elementStyleID) == [ScreenplayElementStyleID.sceneHeading])
    }

    @Test func changedFormatSurvivesSavingAndReopeningTheDocument() throws {
        let fixture = ElementEditorFixture(text: "第一行动作。\n中间这一行。\n最后一行动作。")
        let range = fixture.coordinator.paragraphCache.snapshots[1].utf16Range
        fixture.view.setSelectedRange(NSRange(location: range.location + 1, length: 0))
        fixture.coordinator.applyElement(ScreenplayElementStyleID.character)
        _ = fixture.coordinator.flushPendingChanges()
        let saved = try JSONEncoder().encode(fixture.state.assignments)
        let restored = try JSONDecoder().decode([ScreenplayParagraphElementAssignment].self, from: saved)
        let reopened = ElementEditorFixture(text: fixture.state.text, assignments: restored)
        #expect(reopened.paintedStyle(at: range.location) == ScreenplayElementStyleID.character)
        #expect(reopened.view.string == fixture.view.string)
    }

    @Test func builtInElementMetricsMatchFinalDraft() {
        let styles = Dictionary(uniqueKeysWithValues: ScreenplayElementStyleDefinition.defaultStyles.map { ($0.id, $0) })
        let scene = styles[ScreenplayElementStyleID.sceneHeading]!
        #expect(scene.fontName == "Songti SC")
        #expect(scene.fontSize == 16)
        #expect(scene.lineSpacing == 1.15)
        #expect(scene.spacingBefore == 24)
        #expect(scene.spacingAfter == 0)
        #expect(scene.isUppercase)
        #expect(scene.isBold)
        #expect(!scene.isItalic)
        #expect(scene.leftIndentInches == 1.5)
        let character = styles[ScreenplayElementStyleID.character]!
        #expect(character.fontSize == 14)
        #expect(character.leftIndentInches == 3.5)
        #expect(character.rightBoundaryInches == 7.25)
        #expect(character.spacingBefore == 12)
        #expect(character.alignment == .left)
        #expect(character.isUppercase)
        #expect(character.isBold)
        let parenthetical = styles[ScreenplayElementStyleID.parenthetical]!
        #expect(parenthetical.fontSize == 11)
        let dialogue = styles[ScreenplayElementStyleID.dialogue]!
        #expect(dialogue.leftIndentInches == 2.5)
        #expect(dialogue.rightBoundaryInches == 6)
        #expect(dialogue.spacingBefore == 0)
        #expect(dialogue.spacingAfter == 0)
        #expect(parenthetical.leftIndentInches == 3.1)
        #expect(parenthetical.rightBoundaryInches == 5.5)
        #expect(parenthetical.spacingBefore == 0)
        #expect(parenthetical.spacingAfter == 0)
        let transition = styles[ScreenplayElementStyleID.transition]!
        #expect(transition.alignment == .right)
        #expect(transition.leftIndentInches == 5.5)
        #expect(transition.rightBoundaryInches == 7.1)
        #expect(transition.spacingBefore == 12)
        #expect(transition.spacingAfter == 0)
        let action = styles[ScreenplayElementStyleID.action]!
        #expect(action.fontSize == 13)
        #expect(!action.isBold)
        #expect(action.spacingBefore == 12)
        #expect(action.spacingAfter == 0)
        #expect(ScreenplayProjectFormatStore.shortDramaStyles == ScreenplayElementStyleDefinition.defaultStyles)
    }

    @Test func shortDramaCharacterPresetMigratesToFinalDraft() {
        var style = ScreenplayElementStyleDefinition.defaultStyle(id: ScreenplayElementStyleID.character)!
        style.fontName = "PingFang SC"
        style.fontSize = 12
        style.lineSpacing = 1.35
        style.isUppercase = false
        style.isBold = true
        style.isItalic = false
        style.alignment = .left
        style.leftIndentInches = 48 / 72
        style.rightBoundaryInches = (595.28 - 48) / 72
        style.spacingBefore = 4
        style.spacingAfter = 0
        style.shortcutKey = "3"
        let migrated = ScreenplayElementStyleDefinition.migratingToFDStandardTypography(style)
        #expect(migrated.fontName == "Songti SC")
        #expect(migrated.fontSize == 14)
        #expect(migrated.lineSpacing == 1.15)
        #expect(migrated.leftIndentInches == 3.5)
        #expect(migrated.rightBoundaryInches == 7.25)
        #expect(migrated.isBold)
        #expect(migrated.isUppercase)
        #expect(migrated.spacingBefore == 12)
        #expect(migrated.spacingAfter == 0)
        #expect(migrated.shortcutKey == "3")
        #expect(migrated.nextStyleID == style.nextStyleID)
    }

    @Test func previousActionSpacingMigratesAndKeepsACustomFace() {
        var style = ScreenplayElementStyleDefinition.defaultStyle(id: ScreenplayElementStyleID.action)!
        style.fontName = "Songti SC"
        style.fontSize = 13
        style.spacingBefore = 6
        style.spacingAfter = 6
        let migrated = ScreenplayElementStyleDefinition.migratingToFDStandardTypography(style)
        #expect(migrated.fontName == "Songti SC")
        #expect(migrated.fontSize == 13)
        #expect(migrated.spacingBefore == 12)
        #expect(migrated.spacingAfter == 0)
        style.leftIndentInches = 2.2
        let custom = ScreenplayElementStyleDefinition.migratingToFDStandardTypography(style)
        #expect(custom.leftIndentInches == 2.2)
        #expect(custom.fontName == "Songti SC")
        #expect(custom.spacingBefore == 6)
    }

    @Test func shortDramaSheetMigratesBackToTheDefaultA4Sheet() {
        var options = ScreenplayDocumentOptions()
        options.projectFormat = .shortDrama
        options.pageWidth = 595.28
        options.pageHeight = 841.89
        options.marginLeft = 48
        options.marginRight = 48
        options.marginTop = 54
        options.marginBottom = 48
        options.paperType = "短剧单集"
        options.headerFontName = "PingFang SC"
        options.headerFontSize = 10
        options.headerLeft = "短剧 · 一集一页"
        options.headerRight = "目标 1 分 30 秒"
        options.automaticMores = false
        options.targetScriptLength = 1
        let migrated = options.migratingShortDramaSheet()
        #expect(migrated.pageWidth == 595.28)
        #expect(migrated.pageHeight == 841.89)
        #expect(migrated.marginLeft == 108)
        #expect(migrated.marginRight == 72)
        #expect(migrated.marginTop == 72)
        #expect(migrated.marginBottom == 72)
        #expect(migrated.paperType == "A4")
        #expect(migrated.headerFontName == "PingFang SC")
        #expect(migrated.headerFontSize == 12)
        #expect(migrated.headerLeft == "短剧 · 一集一页")
        #expect(migrated.headerRight == "目标 1 分 30 秒")
        #expect(migrated.projectFormat == .shortDrama)
        #expect(migrated.automaticMores == false)
        #expect(migrated.targetScriptLength == 1)
        var custom = ScreenplayDocumentOptions()
        custom.marginLeft = 90
        #expect(custom.migratingShortDramaSheet() == custom)
    }

    @Test func editorIndentsFollowFinalDraftPageGeometry() throws {
        let text = "动作。\n人物。\n括注。\n对白。\n转场。"
        let paragraphs = FountainParser.paragraphs(in: text)
        let ids = [
            ScreenplayElementStyleID.action,
            ScreenplayElementStyleID.character,
            ScreenplayElementStyleID.parenthetical,
            ScreenplayElementStyleID.dialogue,
            ScreenplayElementStyleID.transition,
        ]
        let assignments = zip(paragraphs, ids).map { paragraph, id in
            ScreenplayParagraphElementAssignment(
                paragraphIndex: paragraph.index,
                elementStyleID: id,
                textFingerprint: paragraph.trimmedText
            )
        }
        let fixture = ElementEditorFixture(text: text, assignments: assignments)
        func layout(at index: Int) throws -> NSParagraphStyle {
            let paragraph = fixture.coordinator.paragraphCache.snapshots[index]
            return try #require(fixture.view.textStorage?.attribute(.paragraphStyle, at: paragraph.utf16Range.location, effectiveRange: nil) as? NSParagraphStyle)
        }
        func font(at index: Int) throws -> NSFont {
            let paragraph = fixture.coordinator.paragraphCache.snapshots[index]
            return try #require(fixture.view.textStorage?.attribute(.font, at: paragraph.utf16Range.location, effectiveRange: nil) as? NSFont)
        }
        let action = try layout(at: 0)
        let character = try layout(at: 1)
        let parenthetical = try layout(at: 2)
        let dialogue = try layout(at: 3)
        let transition = try layout(at: 4)
        #expect(abs(action.headIndent) < 0.5)
        #expect(abs(character.headIndent - 144) < 0.5)
        #expect(abs(parenthetical.headIndent - 115.2) < 0.5)
        #expect(abs(parenthetical.firstLineHeadIndent - parenthetical.headIndent) < 0.01)
        #expect(abs(dialogue.headIndent - 72) < 0.5)
        // Final Draft boundaries are inches from the page's left edge (dialogue
        // ends at 6.0", transitions at 7.1"); the A4 text area ends 1" from its right edge.
        let contentRight = ScreenplayDocumentOptions.a4Width - 72
        #expect(abs(dialogue.tailIndent - (6.0 * 72 - contentRight)) < 0.5)
        #expect(abs(transition.tailIndent - (7.1 * 72 - contentRight)) < 0.5)
        #expect(action.minimumLineHeight == 0)
        #expect(action.maximumLineHeight == 0)
        let actionFont = try font(at: 0)
        #expect(actionFont.familyName == "Songti SC")
        #expect(abs(actionFont.pointSize - 13) < 0.1)
        let characterFont = try font(at: 1)
        let parentheticalFont = try font(at: 2)
        #expect(abs(characterFont.pointSize - 14) < 0.1)
        #expect(abs(parentheticalFont.pointSize - 11) < 0.1)
        #expect(characterFont.fontName != actionFont.fontName)
        let actionColor = fixture.view.textStorage?.attribute(.foregroundColor, at: fixture.coordinator.paragraphCache.snapshots[0].utf16Range.location, effectiveRange: nil) as? NSColor
        let parentheticalColor = fixture.view.textStorage?.attribute(.foregroundColor, at: fixture.coordinator.paragraphCache.snapshots[2].utf16Range.location, effectiveRange: nil) as? NSColor
        #expect(actionColor?.alphaComponent == parentheticalColor?.alphaComponent)
    }

    @Test func exportedElementSettingsUseTheEditorTypeScale() {
        let xml = FinalDraftXMLExporter.xml(title: "样张", screenplayText: "动作。")
        #expect(xml.contains("Font=\"Songti SC\""))
        #expect(xml.contains("Type=\"Scene Heading\""))
        #expect(xml.contains("Size=\"16\""))
        #expect(xml.contains("Size=\"14\""))
        #expect(xml.contains("Size=\"13\""))
        #expect(xml.contains("Size=\"11\""))
        #expect(xml.contains("LeftIndent=\"1.50\""))
        #expect(xml.contains("LeftIndent=\"3.50\""))
        #expect(xml.contains("LeftIndent=\"2.50\""))
        #expect(xml.contains("LeftIndent=\"3.10\""))
        #expect(xml.contains("Style=\"Bold+AllCaps\""))
        #expect(xml.contains("SpaceBefore=\"24\""))
        #expect(xml.contains("SpaceBefore=\"12\""))
        #expect(xml.contains("Style=\"Italic\""))
    }
}

@MainActor
private final class ElementEditorFixture {
    final class State {
        var text: String
        var assignments: [ScreenplayParagraphElementAssignment]
        var cursor = FountainCursorContext.action
        init(text: String, assignments: [ScreenplayParagraphElementAssignment]? = nil) {
            self.text = text
            self.assignments = assignments ?? FountainParser.paragraphs(in: text).map {
                .init(paragraphIndex: $0.index, elementStyleID: ScreenplayElementStyleID.action, textFingerprint: $0.trimmedText)
            }
        }
    }
    let state: State
    let controller = FountainEditorController()
    let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
    let coordinator: FountainTextEditor.Coordinator
    init(text: String, assignments: [ScreenplayParagraphElementAssignment]? = nil) {
        let state = State(text: text, assignments: assignments)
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
        coordinator.lastRepresentedText = text
        coordinator.paragraphCache.replaceAll(text)
        coordinator.applyStyles()
    }
    func paintedStyle(at location: Int) -> String? {
        view.textStorage?.attribute(NSAttributedString.Key("StoryMentor.ScreenplayElementStyleID"), at: location, effectiveRange: nil) as? String
    }
}
