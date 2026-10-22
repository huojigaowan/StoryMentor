import Foundation
import AppKit
import PDFKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct FinalDraftInteroperabilityTests {
    private let external = """
    <?xml version="1.0" encoding="UTF-8"?>
    <FinalDraft DocumentType="Script" Version="1">
      <Content>
        <Paragraph Type="Scene Heading"><SceneProperties Number="12A"/><Text>不规则标题</Text></Paragraph>
        <Paragraph Type="Action"><Text>  她打开门。🔥</Text><LineBreak/><Text>    保留缩进。</Text></Paragraph>
        <Paragraph><DualDialogue>
          <Paragraph Type="Character"><Text>ALICE</Text></Paragraph>
          <Paragraph Type="Dialogue"><Text>Left sentence.</Text></Paragraph>
          <Paragraph Type="Character"><Text>BOB</Text></Paragraph>
          <Paragraph Type="Dialogue"><Text RevisionID="2" Color="#FFFF00000000">Right sentence.</Text></Paragraph>
        </DualDialogue></Paragraph>
      </Content>
      <TitlePage><Content><Paragraph Type="Title"><Text>测试作品</Text></Paragraph><Paragraph><Text>作者</Text></Paragraph></Content></TitlePage>
      <PageLayout TopMargin="60" BottomMargin="65"><PageSize Width="8.5" Height="11"/></PageLayout>
      <HeaderAndFooter HeaderVisible="Yes" HeaderFirstPage="Yes" StartingPage="3"><Header><Paragraph Alignment="Left"><Text>初稿</Text></Paragraph><Paragraph Alignment="Right"><DynamicLabel Type="Page #"/></Paragraph></Header></HeaderAndFooter>
      <ElementSettings Type="Scene Heading"><FontSpec Font="Courier" Size="12" Style="Bold"/><ParagraphSpec LeftIndent="1.5" RightIndent="7.5" Alignment="Left" SpaceBefore="12"/></ElementSettings>
      <Revisions ActiveSet="2" RevisionMode="Yes"><Revision ID="1" Name="White"/><Revision ID="2" Name="Blue" Mark="+" Color="#00000000FFFF"/></Revisions>
    </FinalDraft>
    """

    @Test func externalXMLKeepsParagraphStructureAndProductionInformation() throws {
        let imported = try FinalDraftXMLImporter.parse(xml: external)
        #expect(imported.fountainText.contains("  她打开门。🔥\n    保留缩进。"))
        #expect(!imported.fountainText.contains("\n          "))
        #expect(imported.documentOptions.pageWidth == 612)
        #expect(imported.documentOptions.pageHeight == 792)
        #expect(imported.documentOptions.marginTop == 60)
        #expect(imported.documentOptions.headerLeft == "初稿")
        #expect(imported.documentOptions.headerRight == "{page}")
        #expect(imported.titlePageText == "测试作品\n作者")
        #expect(imported.sceneNumbers[0] == "12A")
        #expect(imported.lossReport.isEmpty)
        let paragraphs = ScreenplayElementResolver.paragraphs(in: imported.fountainText,
            assignments: imported.paragraphAssignments, styles: imported.elementStyles)
        #expect(paragraphs.first?.type == .sceneHeading)
        #expect(paragraphs.first { $0.text == "保留缩进。" }?.type == .action)
        #expect(paragraphs.first { $0.text == "BOB" }?.type == .dualDialogue)
        #expect(paragraphs.first { $0.text == "Right sentence." }?.type == .dialogue)
        let production = try #require(imported.productionOptions)
        #expect(production.revisionSets.map(\.name) == ["White", "Blue"])
        let mark = try #require(production.revisionMarks.first)
        #expect((imported.fountainText as NSString).substring(with: mark.range.nsRange) == "Right sentence.")
        #expect(mark.revisionSetID == production.activeRevisionSetID)
    }

    @Test func actualReadAndImportPathPersistsTheExternalFormatWithoutLetterMigration() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("original.fdx")
        try Data(external.utf8).write(to: file)
        let source = try ScriptIntake.readSource(url: file)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "保真导入", projectFormat: .standard)
        context.insert(project)
        let store = LockedBundleStore(root: root.appendingPathComponent("project"))
        #expect(try ScriptIntake.importFinalDraft(source, project: project, context: context, store: store))
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let options = try JSONDecoder().decode(ScreenplayDocumentOptions.self, from: state.documentOptionsData)
        #expect(options.pageWidth == 612)
        #expect(options.pageHeight == 792)
        #expect(options.titlePageEnabled)
        #expect(options.titlePageText == "测试作品\n作者")
        #expect(project.currentEpisode?.sourceFormat == .fdx)
        #expect(project.currentEpisode?.bodyText == source.text)
        #expect(try Data(contentsOf: store.url("research/source-original.fdx")) == Data(external.utf8))
        let production = try JSONDecoder().decode(ScreenplayProductionOptions.self, from: state.productionOptionsData)
        let scene = try #require(state.sceneRecords.first)
        #expect(production.sceneNumbers[scene.id.uuidString] == "12A")
        #expect(state.elementStyles.first { $0.id == ScreenplayElementStyleID.sceneHeading }?.fontName == "Courier")
        #expect(!state.documentElementAssignments.isEmpty)
        // A second import never overwrites an existing author's document.
        #expect(try !ScriptIntake.importFinalDraft(source, project: project, context: context, store: store))
        #expect(project.screenplayText == source.text)
    }

    @Test func exportUsesExplicitScenesAndRoundTripsDualDialogueAndRevisionRanges() throws {
        let imported = try FinalDraftXMLImporter.parse(xml: external)
        var production = try #require(imported.productionOptions)
        production.sceneNumbers = ["scene-1": "12A & <B>"]
        let xml = FinalDraftXMLExporter.xml(title: "测试作品", screenplayText: imported.fountainText,
            paragraphAssignments: imported.paragraphAssignments, elementStyles: imported.elementStyles,
            options: imported.documentOptions, productionOptions: production, sceneIDs: ["scene-1"])
        #expect(xml.contains("Number=\"12A &amp; &lt;B&gt;\""))
        #expect(xml.contains("<Paragraph><DualDialogue>"))
        let again = try FinalDraftXMLImporter.parse(xml: xml)
        #expect(again.fountainText.contains("Left sentence."))
        #expect(again.fountainText.contains("Right sentence."))
        #expect(again.paragraphAssignments.filter { $0.elementStyleID == ScreenplayElementStyleID.dualDialogue }.count == 1)
        #expect(again.sceneNumbers[0] == "12A & <B>")
        #expect(again.lossReport.discardedDualDialogue.isEmpty)
        let mark = try #require(again.productionOptions?.revisionMarks.first)
        #expect((again.fountainText as NSString).substring(with: mark.range.nsRange) == "Right sentence.")
    }

    @Test func unknownAndUnsupportedInlineStylesAreReportedInsteadOfSilentlyAccepted() throws {
        let xml = "<FinalDraft><Content><Paragraph Type=\"Custom Poem\"><Text Style=\"Bold+Underline\">诗。</Text></Paragraph></Content></FinalDraft>"
        let imported = try FinalDraftXMLImporter.parse(xml: xml)
        #expect(imported.fountainText == "诗。")
        #expect(imported.lossReport.unrecognizedTypes == ["Custom Poem"])
        #expect(!imported.lossReport.degradedParagraphs.isEmpty)
    }

    @Test func nestedScriptNotesDoNotLeakIntoTheManuscriptAndAreReported() throws {
        let xml = "<FinalDraft><Content><Paragraph Type=\"Action\"><Text>正式稿。</Text><ScriptNotes><ScriptNote><Paragraph Type=\"General\"><Text>编辑私注。</Text></Paragraph></ScriptNote></ScriptNotes></Paragraph></Content><TitlePage><Content><Paragraph Type=\"Title\"><Text>书名</Text></Paragraph></Content></TitlePage></FinalDraft>"
        let imported = try FinalDraftXMLImporter.parse(xml: xml)
        #expect(imported.fountainText == "正式稿。")
        #expect(imported.titlePageText == "书名")
        #expect(imported.lossReport.unrecognizedTypes.isEmpty)
        #expect(imported.lossReport.degradedParagraphs.contains { $0.contains("ScriptNote") })
    }

    @Test func ordinaryTextImportPreservesSymbolsAndIndentationUnlessExplicitlyConverted() {
        let source = "  夜色🔥\n    △一行诗\n👩🏽‍💻\n"
        let original = ScriptIntake.analyze(fileName: "诗.txt", text: source)
        #expect(original.parts.first?.body == source)
        let converted = ScriptIntake.analyze(fileName: "诗.txt", text: source, cleaningSymbols: true)
        #expect(converted.parts.first?.body != source)
        #expect(converted.parts.first?.body.contains("🔥") == false)
    }

    @Test func dualDialoguePDFPlacesBothSpeakersOnTheSameRow() throws {
        let imported = try FinalDraftXMLImporter.parse(xml: external)
        var options = imported.documentOptions
        options.titlePageEnabled = false
        let data = try #require(ScreenplayPrintRenderer.render(text: imported.fountainText,
            assignments: imported.paragraphAssignments, styles: imported.elementStyles,
            document: options, production: imported.productionOptions ?? .standard, settings: .init()))
        let pdf = try #require(PDFDocument(data: data))
        let left = try #require(pdf.findString("Left sentence.", withOptions: []).first)
        let right = try #require(pdf.findString("Right sentence.", withOptions: []).first)
        let page = try #require(left.pages.first)
        #expect(right.pages.first === page)
        #expect(left.bounds(for: page).maxX < right.bounds(for: page).minX)
        #expect(abs(left.bounds(for: page).midY - right.bounds(for: page).midY) < 4)
    }

    @Test func longDualDialoguePrintsBothTailsAcrossPages() throws {
        let left = (0..<90).map { "Left line \($0)." }.joined(separator: " ") + " LEFTTAIL."
        let right = (0..<110).map { "Right line \($0)." }.joined(separator: " ") + " RIGHTTAIL."
        let xml = "<FinalDraft><Content><Paragraph><DualDialogue><Paragraph Type=\"Character\"><Text>ALICE</Text></Paragraph><Paragraph Type=\"Dialogue\"><Text>\(left)</Text></Paragraph><Paragraph Type=\"Character\"><Text>BOB</Text></Paragraph><Paragraph Type=\"Dialogue\"><Text>\(right)</Text></Paragraph></DualDialogue></Paragraph></Content></FinalDraft>"
        let imported = try FinalDraftXMLImporter.parse(xml: xml)
        let data = try #require(ScreenplayPrintRenderer.render(text: imported.fountainText,
            assignments: imported.paragraphAssignments, styles: imported.elementStyles,
            document: imported.documentOptions, production: .standard, settings: .init()))
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount > 1)
        #expect(!pdf.findString("LEFTTAIL.", withOptions: []).isEmpty)
        #expect(!pdf.findString("RIGHTTAIL.", withOptions: []).isEmpty)
    }

    @Test func exportReconcilesInsertedAndReorderedExplicitScenesBeforeLookingUpNumbers() throws {
        let workspace = ScreenplayWorkspaceState(projectID: UUID())
        let old = "INT. ROOM - DAY\n\n她等。\n\n不规则标题\n\n他走。"
        let heading = try #require(FountainParser.paragraphs(in: old).first { $0.trimmedText == "不规则标题" })
        workspace.documentElementAssignments = [.init(paragraphIndex: heading.index,
            elementStyleID: ScreenplayElementStyleID.sceneHeading, textFingerprint: heading.trimmedText)]
        let ids = FinalDraftXMLExporter.reconcileSceneIDs(text: old, workspace: workspace)
        #expect(ids.count == 2)
        var production = ScreenplayProductionOptions.standard
        production.sceneNumbers = [ids[0]: "8A", ids[1]: "9B"]
        let changed = "EXT. NEW - NIGHT\n\n新场。\n\n不规则标题\n\n他走。\n\nINT. ROOM - DAY\n\n她等。"
        let updated = try #require(FountainParser.paragraphs(in: changed).first { $0.trimmedText == "不规则标题" })
        let action = try #require(FountainParser.paragraphs(in: changed).first { $0.trimmedText == "新场。" })
        workspace.documentElementAssignments = [.init(paragraphIndex: updated.index,
            elementStyleID: ScreenplayElementStyleID.sceneHeading, textFingerprint: updated.trimmedText),
            .init(paragraphIndex: action.index, elementStyleID: ScreenplayElementStyleID.action, textFingerprint: action.trimmedText)]
        let current = FinalDraftXMLExporter.reconcileSceneIDs(text: changed, workspace: workspace)
        #expect(current.count == 3)
        #expect(current[1] == ids[1])
        #expect(current[2] == ids[0])
        let xml = FinalDraftXMLExporter.xml(title: "test", screenplayText: changed,
            paragraphAssignments: workspace.documentElementAssignments, elementStyles: workspace.elementStyles,
            productionOptions: production, sceneIDs: current)
        let imported = try FinalDraftXMLImporter.parse(xml: xml)
        let paragraphs = FountainParser.paragraphs(in: imported.fountainText).filter { !$0.trimmedText.isEmpty }
        let numbers = Dictionary(uniqueKeysWithValues: imported.sceneNumbers.map { (paragraphs[$0.key].trimmedText, $0.value) })
        #expect(numbers["不规则标题"] == "9B")
        #expect(numbers["INT. ROOM - DAY"] == "8A")
        #expect(numbers["EXT. NEW - NIGHT"] == nil)
    }

    @Test(arguments: [false, true])
    func sourceThroughActualDocumentViewAndExportPreservesFDXLiterals(importWhileOpen: Bool) async throws {
        let xml = "<FinalDraft><Content><Paragraph Type=\"Scene Heading\"><SceneProperties Number=\"21A\"/><Text>非标准标题</Text></Paragraph><Paragraph Type=\"Action\"><Text>@保留署名</Text></Paragraph><Paragraph Type=\"Action\"><Text>  !保留缩进🔥</Text></Paragraph><Paragraph Type=\"General\"><Text>::保留字面符号</Text></Paragraph></Content></FinalDraft>"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("literal.fdx")
        try Data(xml.utf8).write(to: file)
        let source = try ScriptIntake.readSource(url: file)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        let project = StoryProject(title: "导入到真实编辑器", projectFormat: .standard)
        container.mainContext.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        let store = LockedBundleStore(root: root.appendingPathComponent("project"))
        if !importWhileOpen { #expect(try ScriptIntake.importFinalDraft(source, project: project, context: container.mainContext, store: store)) }
        let key = "storymentor.planning.mode"
        let preference = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(ScreenplayPlanningMode.script.rawValue, forKey: key)
        defer { if let preference { UserDefaults.standard.set(preference, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        let controller = FountainEditorController()
        let view = MinimalScreenplayDocumentView(project: project, documents: [project], writingSeed: .constant(""),
            onCreateDocument: { nil }, onSelectDocument: { _ in }, onRenameDocument: { _ in }, editorController: controller)
            .environment(AISettingsStore()).modelContainer(container).frame(width: 1100, height: 820)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 820),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
        defer {
            window.contentView = nil; window.close()
            if let versions = try? ScreenplayVersionStore.root(for: project.currentDocumentID) { try? FileManager.default.removeItem(at: versions) }
        }
        for _ in 0..<100 {
            if controller.flushEditing() != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(350))
        if importWhileOpen { #expect(try ScriptIntake.importFinalDraft(source, project: project, context: container.mainContext, store: store)) }
        try await Task.sleep(for: .milliseconds(450))
        #expect(controller.flushEditing() == source.text)
        #expect(project.screenplayText == source.text)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: container.mainContext)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: container.mainContext, editor: controller)
        let exported = try FinalDraftEditorExport.prepare(session: session)
        #expect(exported.contains("@保留署名"))
        #expect(exported.contains("  !保留缩进🔥"))
        #expect(exported.contains("::保留字面符号"))
        let reimported = try FinalDraftXMLImporter.parse(xml: exported)
        #expect(reimported.fountainText == source.text)
        #expect(reimported.sceneNumbers[0] == "21A")
        let elements = ScreenplayElementResolver.paragraphs(in: reimported.fountainText,
            assignments: reimported.paragraphAssignments, styles: reimported.elementStyles)
        #expect(elements.first?.type == .sceneHeading)
        #expect(elements.first { $0.text == "@保留署名" }?.type == .action)
    }

    @Test func originalTXTStaysLiteralThroughRealEditorPasteSnapshotReopenAndTextExport() async throws {
        let original = "  夜色🔥\n    林乔：“不要替我换行。”\n@署名\n\n    留白。\n"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("原稿.txt")
        try Data(original.utf8).write(to: file)
        let source = try ScriptIntake.readSource(url: file)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        let project = StoryProject(title: "原文导入保真", projectFormat: .standard)
        container.mainContext.insert(project)
        let store = LockedBundleStore(root: root.appendingPathComponent("project"))
        let outcome = try ScriptMaterialImport.importScript(source.text, fileName: source.fileName, fillingEmptyText: true,
            project: project, context: container.mainContext,
            session: try WorkshopSession(projectID: project.id, store: store), store: store)
        #expect(outcome.text == .filled)
        #expect(project.currentEpisode?.sourceFormat == .plainText)
        let key = "storymentor.planning.mode", preference = UserDefaults.standard.object(forKey: "storymentor.planning.mode")
        UserDefaults.standard.set(ScreenplayPlanningMode.script.rawValue, forKey: key)
        defer {
            if let preference { UserDefaults.standard.set(preference, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            if let versions = try? ScreenplayVersionStore.root(for: project.currentDocumentID) { try? FileManager.default.removeItem(at: versions) }
        }
        func open(_ controller: FountainEditorController) -> NSWindow {
            let content = MinimalScreenplayDocumentView(project: project, documents: [project], writingSeed: .constant(""),
                onCreateDocument: { nil }, onSelectDocument: { _ in }, onRenameDocument: { _ in }, editorController: controller)
                .environment(AISettingsStore()).modelContainer(container).frame(width: 1100, height: 820)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 820),
                styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: content); window.orderFront(nil)
            return window
        }
        func ready(_ controller: FountainEditorController) async throws {
            for _ in 0..<100 {
                if controller.flushEditing() != nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            try await Task.sleep(for: .milliseconds(300))
        }
        func paper(_ view: NSView?) -> ScreenplayPaperTextView? {
            guard let view else { return nil }
            return (view as? ScreenplayPaperTextView) ?? view.subviews.lazy.compactMap { paper($0) }.first
        }
        let controller = FountainEditorController(), window = open(controller)
        defer { window.contentView = nil; window.close() }
        try await ready(controller)
        #expect(controller.flushEditing() == original)
        #expect(project.screenplayText == original)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: container.mainContext)
        let checkpoint = try ScreenplayVersionStore.checkpoint(project: project, workspace: state,
            text: project.screenplayText, title: "原文快照", source: "test")
        #expect(checkpoint.fountainText == original)
        let live = try #require(paper(window.contentView))
        let addition = "林乔：“这是新写的整行。”\n@第二署名🔥\n"
        live.insertText(addition, replacementRange: NSRange(location: original.utf16.count, length: 0))
        _ = controller.flushEditing()
        try await Task.sleep(for: .milliseconds(200))
        let expected = original + addition
        #expect(controller.flushEditing() == expected)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: container.mainContext, editor: controller)
        let captured = try ScreenplayTextExport.capture(session: session)
        let exported = try await ScreenplayPlainTextDocument(text: captured).snapshot(contentType: .utf8PlainText)
        #expect(exported == Data(expected.utf8))
        window.contentView = nil; window.close()
        let reopenedController = FountainEditorController(), reopened = open(reopenedController)
        defer { reopened.contentView = nil; reopened.close() }
        try await ready(reopenedController)
        #expect(reopenedController.flushEditing() == expected)
        #expect(project.screenplayText == expected)
        #expect(project.currentEpisode?.sourceFormat == .plainText)
    }
}
