import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayPDFTypographyTests {
    private let text = "内. 账房 - 夜\n\n沈清晏\n（低声）\n回来了。"

    private func export(
        text: String,
        styles: [ScreenplayElementStyleDefinition],
        assignments: [ScreenplayParagraphElementAssignment] = [],
        options: ScreenplayDocumentOptions = ScreenplayDocumentOptions()
    ) throws -> PDFDocument {
        let file = try ManuscriptExport.screenplayFile(
            projectTitle: "排版测试", part: "第1集", text: text,
            assignments: assignments, styles: styles,
            document: options, production: .standard
        )
        return try #require(PDFDocument(data: file.data))
    }

    private func bounds(_ text: String, in pdf: PDFDocument) throws -> CGRect {
        let selection = try #require(pdf.findString(text, withOptions: []).first)
        let page = try #require(selection.pages.first)
        return selection.bounds(for: page)
    }

    @Test func centeredDialogueMatchesLiveEditorAndUpdatesOnNextExport() throws {
        var styles = ScreenplayElementStyleDefinition.defaultStyles
        let dialogue = try #require(styles.firstIndex { $0.id == ScreenplayElementStyleID.dialogue })
        styles[dialogue].alignment = .center
        styles[dialogue].fontSize = 9
        // Deliberately asymmetric stored boundaries: the editor recenters this column.
        styles[dialogue].leftIndentInches = 3
        styles[dialogue].rightBoundaryInches = 5
        let options = ScreenplayDocumentOptions()
        let editor = FountainTextEditor(
            text: .constant(text), paragraphAssignments: .constant([]),
            cursorContext: .constant(.action), elementStyles: styles,
            controller: FountainEditorController(), focusSceneIndex: -1,
            zoomScale: 1.25, documentOptionsOverride: options
        )
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        defer { FountainTextEditor.dismantleNSView(scroll, coordinator: coordinator) }
        let paper = try #require(scroll.documentView as? NSTextView)
        let storage = try #require(paper.textStorage)
        let location = (text as NSString).range(of: "回来了。").location
        let paragraph = try #require(storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)
        let font = try #require(storage.attribute(.font, at: location, effectiveRange: nil) as? NSFont)
        #expect(paragraph.alignment == .center)
        #expect(abs(font.pointSize / 1.25 - 9) < 0.01)

        let smallPDF = try export(text: text, styles: styles)
        let small = try bounds("回来了。", in: smallPDF)
        let bodyCenter = (options.marginLeft + options.pageWidth - options.marginRight) / 2
        #expect(abs(small.midX - bodyCenter) < 2)
        #expect(small.width < 45)
        #expect(!(smallPDF.string ?? "").contains("第1集"))

        styles[dialogue].alignment = .left
        styles[dialogue].fontSize = 18
        styles[dialogue].leftIndentInches = 2
        let changed = try bounds("回来了。", in: export(text: text, styles: styles))
        #expect(abs(changed.minX - 144) < 2)
        #expect(changed.width > small.width * 1.8)
    }

    @Test func explicitCustomElementsAndPageSettingsReachPDF() throws {
        let custom = ScreenplayElementStyleDefinition(
            id: "custom.speech", name: "小号居中对白",
            baseTypeRawValue: FountainElementType.dialogue.rawValue,
            fontSize: 8, alignment: .center,
            leftIndentInches: 2.5, rightBoundaryInches: 5.5,
            nextStyleID: ScreenplayElementStyleID.action, isBuiltIn: false
        )
        let source = "这是一段被手动设为对白的文字。"
        let assignments = [ScreenplayParagraphElementAssignment(
            paragraphIndex: 0, elementStyleID: custom.id, textFingerprint: source
        )]
        var options = ScreenplayDocumentOptions()
        options.pageWidth = 540
        options.pageHeight = 720
        options.marginLeft = 90
        options.marginRight = 54
        let pdf = try export(text: source, styles: ScreenplayElementStyleDefinition.defaultStyles + [custom],
                             assignments: assignments, options: options)
        let page = try #require(pdf.page(at: 0))
        #expect(page.bounds(for: .mediaBox).size == CGSize(width: 540, height: 720))
        let line = try bounds(source, in: pdf)
        #expect(abs(line.midX - 288) < 2)
        #expect(line.width < 150)
    }

    @Test func elementLineSpacingAndPageBreaksAreHonored() throws {
        var styles = ScreenplayElementStyleDefinition.defaultStyles
        let dialogue = try #require(styles.firstIndex { $0.id == ScreenplayElementStyleID.dialogue })
        let source = "沈清晏\n第一句。\n第二句。"
        let normal = try export(text: source, styles: styles)
        let normalGap = try bounds("第一句。", in: normal).midY - bounds("第二句。", in: normal).midY
        styles[dialogue].lineSpacing = 2
        var options = ScreenplayDocumentOptions()
        options.lineSpacing = "Loose"
        let loose = try export(text: source, styles: styles, options: options)
        let looseGap = try bounds("第一句。", in: loose).midY - bounds("第二句。", in: loose).midY
        #expect(looseGap > normalGap * 1.5)

        let scene = try #require(styles.firstIndex { $0.id == ScreenplayElementStyleID.sceneHeading })
        styles[scene].startsNewPage = true
        let pages = try export(text: "内. 账房 - 夜\n\n她推门。\n\n外. 院子 - 日\n\n她停下。", styles: styles)
        #expect(pages.pageCount == 2)
    }
}
