import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    nonisolated static var finalDraftDocument: UTType {
        UTType(filenameExtension: "fdx")
            ?? UTType(
                exportedAs: "com.liuyicheng.storymentor.final-draft-xml",
                conformingTo: .xml
            )
    }
}

/// The result of converting a Final Draft document into the app's Fountain
/// interchange text. Assignments are returned separately because Fountain
/// cannot represent every Final Draft element without leaking implementation
/// syntax into the author's document.
struct FinalDraftImportResult {
    let fountainText: String
    let paragraphAssignments: [ScreenplayParagraphElementAssignment]
    let documentOptions: ScreenplayDocumentOptions
    let titlePageText: String
    let productionOptions: ScreenplayProductionOptions?
    let sceneNumbers: [Int: String]
    let lossReport: FDXImportLossReport
    let elementStyles: [ScreenplayElementStyleDefinition]

    init(fountainText: String, paragraphAssignments: [ScreenplayParagraphElementAssignment], documentOptions: ScreenplayDocumentOptions = ScreenplayDocumentOptions(), titlePageText: String = "", productionOptions: ScreenplayProductionOptions? = nil, sceneNumbers: [Int: String] = [:], lossReport: FDXImportLossReport = .empty, elementStyles: [ScreenplayElementStyleDefinition] = []) {
        self.fountainText = fountainText; self.paragraphAssignments = paragraphAssignments
        self.documentOptions = documentOptions; self.titlePageText = titlePageText; self.productionOptions = productionOptions; self.sceneNumbers = sceneNumbers
        self.lossReport = lossReport
        self.elementStyles = elementStyles
    }
}

/// A native Final Draft XML document. Fountain remains the editable source of
/// truth inside StoryMentor, while explicit paragraph assignments are accepted
/// at the delivery boundary so custom element choices are not silently reduced
/// to the parser's heuristic type.
final class FinalDraftDocument: WritableDocument {
    nonisolated static var writableContentTypes: [UTType] {
        [.finalDraftDocument]
    }

    private let data: Data

    init(xml: String) {
        data = Data(xml.utf8)
    }

    nonisolated func writer(
        configuration: sending WriteConfiguration
    ) -> sending FileWrapperDocumentWriter<Data> {
        FileWrapperDocumentWriter(configuration) { snapshot, _ in
            FileWrapper(regularFileWithContents: snapshot)
        }
    }

    func snapshot(contentType: UTType) async throws -> sending Data {
        data
    }
}

enum FinalDraftXMLExporter {
    /// Call only from an explicit export operation, after the editor has
    /// published text and element choices. Scene IDs must be matched to this
    /// exact source; zipping stale records with newly parsed scenes misnumbers
    /// inserted and reordered scenes.
    static func reconcileSceneIDs(text: String, workspace: ScreenplayWorkspaceState) -> [String] {
        let overrides = ScreenplayScenes.headingOverrides(assignments: workspace.documentElementAssignments,
                                                          styles: workspace.elementStyles)
        let scenes = FountainParser.scenes(in: text, overrides: overrides)
        let records = workspace.reconcileScenes(scenes)
        return zip(scenes, records).compactMap { scene, record in scene.hasHeading ? record.id.uuidString : nil }
    }

    /// `paragraphAssignments` may be scene-local or document-global. Matching
    /// first uses paragraph index and then a unique text fingerprint, allowing
    /// older workspaces to migrate without losing explicit style choices.
    static func xml(
        title: String,
        screenplayText: String,
        paragraphAssignments: [ScreenplayParagraphElementAssignment] = [],
        elementStyles: [ScreenplayElementStyleDefinition] = [],
        options: ScreenplayDocumentOptions = ScreenplayDocumentOptions(),
        productionOptions: ScreenplayProductionOptions? = nil,
        sceneIDs: [String] = [],
        preservesLiteralText: Bool = false
    ) -> String {
        // Offsets, explicit element choices and revision marks all belong to
        // the exact editor source. Normalizing it here would move those ranges.
        let paragraphs = FountainParser.paragraphs(in: screenplayText)
        let contentStart = paragraphs.firstIndex {
            !$0.trimmedText.isEmpty
        } ?? paragraphs.startIndex
        let availableStyles = elementStyles + ScreenplayElementStyleDefinition.defaultStyles.filter { builtIn in
            !elementStyles.contains { $0.id == builtIn.id }
        }
        let stylesByID = Dictionary(availableStyles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let assignmentLookup = ScreenplayParagraphAssignmentReconciler.AssignmentLookup(
            assignments: paragraphAssignments, validStyleIDs: Set(stylesByID.keys), prefixWindow: 2,
            liveFingerprints: Set(paragraphs.map(\.trimmedText)))
        var sceneNumberIndex = 0
        var emitted: [(type: FountainElementType, xml: String)] = []
        var cueNames: [String] = []
        var locations: [String] = []
        
        for paragraph in paragraphs[contentStart...] {
            let explicit = assignmentLookup.match(paragraph).flatMap { stylesByID[$0.elementStyleID]?.baseType }
                ?? paragraph.inferredType
            let sceneNumber: String? = {
                guard explicit == .sceneHeading, !paragraph.trimmedText.isEmpty else { return nil }
                defer { sceneNumberIndex += 1 }
                guard sceneIDs.indices.contains(sceneNumberIndex), let productionOptions else { return nil }
                return productionOptions.sceneNumbers[sceneIDs[sceneNumberIndex]]
            }()
            guard let xml = paragraphXML(
                paragraph,
                explicitType: explicit,
                sceneNumber: sceneNumber,
                production: productionOptions,
                preservesLiteralText: preservesLiteralText
            ) else { continue }
            switch explicit {
            case .character, .dualDialogue:
                let name = FountainParser.strippedCharacterCueName(paragraph.trimmedText)
                if !name.isEmpty { cueNames.append(name) }
            case .sceneHeading:
                if let place = ScreenplaySmartType.location(inHeading: paragraph.trimmedText) { locations.append(place) }
            default:
                break
            }
            
            emitted.append((explicit, xml))
        }
        let body = dialogueXML(emitted)
        let cleanTitle = title.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let titleContent = options.titlePageText.trimmingCharacters(in: .whitespacesAndNewlines)
        let titlePage = (options.titlePageEnabled || !titleContent.isEmpty || !cleanTitle.isEmpty) ? """

          <TitlePage>
            <Content>
              <Paragraph Type="Title"><Text>\(xmlEscaped(titleContent.isEmpty ? cleanTitle : titleContent))</Text></Paragraph>
            </Content>
          </TitlePage>
        """ : ""

        let encodedOptions = (try? JSONEncoder().encode(options)).map { $0.base64EncodedString() } ?? ""
        let encodedProduction = productionOptions.flatMap { try? JSONEncoder().encode($0) }.map { $0.base64EncodedString() } ?? ""

        // Final Draft's SmartType lists carry the script's own names and
        // places, as Final Draft builds them; stored entries come after.
        var smartTypeOptions = options
        let storedNames = options.smartTypeEntries["characters"] ?? []
        smartTypeOptions.smartTypeEntries["characters"] = uniqued(
            cueNames + ScreenplaySmartType.cleanedStoredNames(storedNames, documentNames: cueNames))
        smartTypeOptions.smartTypeEntries["locations"] = uniqued(locations + (options.smartTypeEntries["locations"] ?? []))
        let smartType = smartTypeXML(smartTypeOptions)
        let documentLayout = pageLayoutXML(options)
        let headerFooter = headerFooterXML(options)
        let continueds = continuedsXML(options)
        let revisions = revisionsXML(productionOptions)
        let elementSettings = elementSettingsXML(styles: elementStyles)
        return """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <FinalDraft DocumentType="Script" Template="No" Version="1">
          <Content>
        \(body)
          </Content>\(titlePage)
        \(headerFooter)
        \(documentLayout)
        \(smartType)
        \(continueds)
        \(revisions)
        \(elementSettings)
        <TargetScriptLength>\(options.targetScriptLength)</TargetScriptLength>
          <StoryMentorMetadata version="1" options="\(encodedOptions)" production="\(encodedProduction)" />
        </FinalDraft>
        """
    }

    private static func pageLayoutXML(_ o: ScreenplayDocumentOptions) -> String {
        "<PageLayout BottomMargin=\"\(fdPoints(o.marginBottom))\" TopMargin=\"\(fdPoints(o.marginTop))\" LeftMargin=\"\(fdPoints(o.marginLeft))\" RightMargin=\"\(fdPoints(o.marginRight))\" HeaderMargin=\"\(fdPoints(o.headerDistance))\" FooterMargin=\"\(fdPoints(o.footerDistance))\" BreakDialogueAndActionAtSentences=\"\(o.breakAtSentences ? "Yes" : "No")\" UsesSmartQuotes=\"\(o.smartQuotes ? "Yes" : "No")\"><PageSize Height=\"\(String(format: "%.5f", o.pageHeight / 72))\" Width=\"\(String(format: "%.5f", o.pageWidth / 72))\"/></PageLayout>"
    }

    private static func headerFooterXML(_ o: ScreenplayDocumentOptions) -> String {
        func row(_ text: String, alignment: String) -> String {
            guard !text.isEmpty else { return "" }
            let runs = text.components(separatedBy: "{page}").map { "<Text>\(xmlEscaped($0))</Text>" }
                .joined(separator: "<DynamicLabel Type=\"Page #\"/>")
            return "<Paragraph Alignment=\"\(alignment)\">\(runs)</Paragraph>"
        }
        let header = row(o.headerLeft, alignment: "Left") + row(o.headerCenter, alignment: "Center") + row(o.headerRight, alignment: "Right")
        let footer = row(o.footerLeft, alignment: "Left") + row(o.footerCenter, alignment: "Center") + row(o.footerRight, alignment: "Right")
        return "<HeaderAndFooter FooterFirstPage=\"\(o.showFooterOnFirstPage ? "Yes" : "No")\" FooterVisible=\"\(o.showFooter ? "Yes" : "No")\" HeaderFirstPage=\"\(o.showHeaderOnFirstPage ? "Yes" : "No")\" HeaderVisible=\"\(o.showHeader ? "Yes" : "No")\" StartingPage=\"\(o.firstPageNumber)\"><Header>\(header)</Header><Footer>\(footer)</Footer></HeaderAndFooter>"
    }

    private static func uniqued(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.uppercased()).inserted }
    }

    private static func smartTypeXML(_ o: ScreenplayDocumentOptions) -> String { let e=o.smartTypeEntries; func items(_ key:String,_ tag:String)->String { (e[key] ?? []).map{"<\(tag)>\(xmlEscaped($0))</\(tag)>"}.joined() }; return "<SmartType><Characters>\(items("characters","Character"))</Characters><Extensions>\(items("extensions","Extension"))</Extensions><SceneIntros>\(items("intExt","SceneIntro"))</SceneIntros><Locations>\(items("locations","Location"))</Locations><TimesOfDay>\(items("times","TimeOfDay"))</TimesOfDay><Transitions>\(items("transitions","Transition"))</Transitions></SmartType>" }
    private static func continuedsXML(_ o: ScreenplayDocumentOptions) -> String { "<MoresAndContinueds><DialogueBreaks AutomaticCharacterContinueds=\"\(o.automaticContinueds ? "Yes" : "No")\" BottomOfPage=\"\(o.automaticMores ? "Yes" : "No")\" DialogueBottom=\"\(xmlEscaped(o.moreText))\" DialogueTop=\"\(xmlEscaped(o.continuedText))\" TopOfNext=\"\(o.automaticMores ? "Yes" : "No")\"/><SceneBreaks ContinuedNumber=\"\(o.continuedPageNumbers ? "Yes" : "No")\" SceneBottom=\"(CONTINUED)\" SceneTop=\"CONTINUED:\"/></MoresAndContinueds>" }
    private static func revisionsXML(_ p: ScreenplayProductionOptions?) -> String {
        guard let p else { return "<Revisions/>" }
        let revisions = p.revisionSets.enumerated().map { index, revision in
            "<Revision ID=\"\(index + 1)\" Name=\"\(xmlEscaped(revision.name))\" Mark=\"\(xmlEscaped(revision.mark))\" Color=\"\(xmlEscaped(revision.textColorHex))\" PageColor=\"\(xmlEscaped(revision.pageColorHex))\" FullRevision=\"\(revision.isFullDraft ? "Yes" : "No")\"/>"
        }.joined()
        let active = p.revisionSets.firstIndex { $0.id == p.activeRevisionSetID }.map { $0 + 1 } ?? 1
        return "<Revisions ActiveSet=\"\(active)\" RevisionMode=\"\(p.revisionMode ? "Yes" : "No")\" ShowPageColor=\"\(p.showPageColors ? "Yes" : "No")\">\(revisions)</Revisions>"
    }

    /// FDX nests both complete Character/Dialogue blocks inside a Paragraph
    /// containing DualDialogue. The right cue alone is not a dual dialogue.
    private static func dialogueXML(_ rows: [(type: FountainElementType, xml: String)]) -> String {
        var groups: [Int: Int] = [:]
        for right in rows.indices where rows[right].type == .dualDialogue {
            var left = right - 1
            while left >= 0, [.dialogue, .parenthetical].contains(rows[left].type) { left -= 1 }
            guard left >= 0, rows[left].type == .character else { continue }
            var end = right + 1
            while end < rows.count, [.dialogue, .parenthetical].contains(rows[end].type) { end += 1 }
            groups[left] = end
        }
        var output: [String] = []
        var index = 0
        while index < rows.count {
            if let end = groups[index] {
                let inner = rows[index..<end].map(\.xml).joined(separator: "\n")
                output.append("    <Paragraph><DualDialogue>\n\(inner)\n    </DualDialogue></Paragraph>")
                index = end
            } else {
                output.append(rows[index].xml)
                index += 1
            }
        }
        return output.joined(separator: "\n")
    }
    private static func elementSettingsXML(
        styles: [ScreenplayElementStyleDefinition]
    ) -> String {
        let catalog = styles.isEmpty
            ? ScreenplayElementStyleDefinition.defaultStyles
            : styles + ScreenplayElementStyleDefinition.defaultStyles.filter { builtIn in
                !styles.contains { $0.id == builtIn.id }
            }
        let types: [(String, String)] = [
            ("Action", ScreenplayElementStyleID.action),
            ("Character", ScreenplayElementStyleID.character),
            ("Dialogue", ScreenplayElementStyleID.dialogue),
            ("Parenthetical", ScreenplayElementStyleID.parenthetical),
            ("Scene Heading", ScreenplayElementStyleID.sceneHeading),
            ("Transition", ScreenplayElementStyleID.transition),
            ("General", ScreenplayElementStyleID.general),
            ("Shot", ScreenplayElementStyleID.shot),
            ("Lyrics", ScreenplayElementStyleID.lyrics),
        ]
        return types.map { name, id in
            let style = catalog.first { $0.id == id }
                ?? ScreenplayElementStyleDefinition.defaultStyle(id: id)!
            return elementSettingXML(type: name, style: style)
        }.joined(separator: "\n")
    }

    private static func elementSettingXML(
        type: String,
        style: ScreenplayElementStyleDefinition
    ) -> String {
        var adornments: [String] = []
        if style.isBold { adornments.append("Bold") }
        if style.isItalic { adornments.append("Italic") }
        if style.isUppercase { adornments.append("AllCaps") }
        let alignment: String = switch style.alignment {
        case .left: "Left"
        case .center: "Center"
        case .right: "Right"
        }
        return "<ElementSettings Type=\"\(type)\"><FontSpec AdornmentStyle=\"0\" Background=\"#FFFFFFFFFFFF\" Color=\"#000000000000\" Font=\"\(xmlEscaped(style.fontName))\" RevisionID=\"0\" Size=\"\(fdPoints(style.fontSize))\" Style=\"\(adornments.joined(separator: "+"))\"/><ParagraphSpec Alignment=\"\(alignment)\" FirstIndent=\"0.00\" Leading=\"Regular\" LeftIndent=\"\(String(format: "%.2f", style.leftIndentInches))\" RightIndent=\"\(String(format: "%.2f", style.rightBoundaryInches))\" SpaceBefore=\"\(fdPoints(style.spacingBefore))\" Spacing=\"\(fdPoints(style.lineSpacing))\" SpaceAfter=\"\(fdPoints(style.spacingAfter))\"/></ElementSettings>"
    }

    private static func fdPoints(_ value: Double) -> String {
        abs(value - value.rounded()) < 0.001
            ? String(format: "%.0f", value)
            : String(format: "%.2f", value)
    }

    private static func explicitType(
        for paragraph: FountainParagraphSnapshot,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition]
    ) -> FountainElementType {
        // Callers may provide only the assignments persisted by an older
        // workspace. Built-ins are still resolved so those assignments remain
        // meaningful without forcing every export call site to rebuild the
        // style catalog first.
        let availableStyles = styles + ScreenplayElementStyleDefinition.defaultStyles.filter { builtIn in
            !styles.contains { supplied in supplied.id == builtIn.id }
        }
        let trimmed = paragraph.trimmedText
        if let assignment = assignments.first(where: {
            $0.paragraphIndex == paragraph.index
                && ($0.textFingerprint.isEmpty
                    || $0.textFingerprint == trimmed)
        }), let style = availableStyles.first(where: {
            $0.id == assignment.elementStyleID
        }) {
            return style.baseType
        }

        let exactMatches = assignments.filter {
            !$0.textFingerprint.isEmpty
                && $0.textFingerprint == trimmed
        }
        if exactMatches.count == 1,
           let style = availableStyles.first(where: {
               $0.id == exactMatches[0].elementStyleID
           }) {
            return style.baseType
        }
        return paragraph.inferredType
    }

    private static func paragraphXML(
        _ paragraph: FountainParagraphSnapshot,
        explicitType: FountainElementType,
        sceneNumber: String? = nil,
        production: ScreenplayProductionOptions? = nil,
        preservesLiteralText: Bool = false
    ) -> String? {
        var text = paragraph.rawText.trimmingCharacters(in: .newlines)
        if explicitType == .pageBreak {
            return "    <Paragraph Type=\"Page Break\"><Text></Text></Paragraph>"
        }
        guard !text.isEmpty else { return nil }

        let type: String
        switch explicitType {
        case .general:
            type = "General"
            text = stripPrefix(text, prefixes: ["::"])
        case .sceneHeading:
            type = "Scene Heading"
        case .action:
            type = "Action"
            text = stripPrefix(text, prefixes: ["!"])
        case .character:
            type = "Character"
            text = text.trimmingCharacters(
                in: CharacterSet(charactersIn: "@^ ")
            )
        case .parenthetical:
            type = "Parenthetical"
        case .dialogue:
            type = "Dialogue"
        case .dualDialogue:
            // Dual dialogue is a relationship between two consecutive
            // Character/Dialogue blocks, not a standalone Final Draft
            // paragraph type. Emit a valid Character paragraph and retain
            // legacy import support for older StoryMentor-generated files.
            type = "Character"
            text = text.trimmingCharacters(in: CharacterSet(charactersIn: "@^ "))
        case .transition:
            type = "Transition"
            text = text.trimmingCharacters(
                in: CharacterSet(charactersIn: ">< ")
            )
        case .shot:
            type = "Shot"
            text = stripPrefix(text, prefixes: [">>"])
        case .lyrics:
            type = "Lyrics"
            text = stripPrefix(text, prefixes: ["~"])
        case .section:
            type = "Section"
            text = stripPrefix(text, prefixes: ["#"])
        case .synopsis:
            type = "Synopsis"
            text = stripPrefix(text, prefixes: ["="])
        case .note:
            type = "Note"
            if text.hasPrefix("[["), text.hasSuffix("]]"), text.count >= 4 {
                text = String(text.dropFirst(2).dropLast(2))
            }
        case .pageBreak:
            return "    <Paragraph Type=\"Page Break\"><Text></Text></Paragraph>"
        }

        // FDX paragraphs already carry their element type. A literal leading
        // @, !, # or ~ in an imported text run is authored text, not Fountain.
        if preservesLiteralText { text = paragraph.rawText.trimmingCharacters(in: .newlines) }

        guard !text.isEmpty else { return nil }
        let scene = explicitType == .sceneHeading ? "<SceneProperties Length=\"0/8\" Page=\"1\" Title=\"\"\(sceneNumber.map { " Number=\"\(xmlEscaped($0))\"" } ?? "")/>" : ""
        let local = (paragraph.rawText as NSString).range(of: text).location
        let start = paragraph.utf16Range.location + (local == NSNotFound ? 0 : local)
        let runs = textXML(text, sourceStart: start, production: production)
        return "    <Paragraph Type=\"\(type)\">\(scene)\(runs)</Paragraph>"
    }

    private static func textXML(_ text: String, sourceStart: Int, production: ScreenplayProductionOptions?) -> String {
        let source = text as NSString
        let whole = NSRange(location: sourceStart, length: source.length)
        var breaks: Set<Int> = [0, source.length]
        let ranges = (production?.revisionMarks.map { $0.range.nsRange } ?? [])
            + (production?.colorMarks.map { $0.range.nsRange } ?? [])
        for range in ranges {
            let overlap = NSIntersectionRange(range, whole)
            if overlap.length > 0 {
                breaks.insert(overlap.location - sourceStart)
                breaks.insert(NSMaxRange(overlap) - sourceStart)
            }
        }
        let offsets = breaks.sorted()
        return zip(offsets, offsets.dropFirst()).map { start, end in
            var attributes = ""
            let location = sourceStart + start
            if let production,
               let mark = production.revisionMarks.last(where: { NSLocationInRange(location, $0.range.nsRange) }),
               let index = production.revisionSets.firstIndex(where: { $0.id == mark.revisionSetID }) {
                attributes += " RevisionID=\"\(index + 1)\""
            }
            if let color = production?.colorMarks.last(where: { NSLocationInRange(location, $0.range.nsRange) })?.textColorHex {
                attributes += " Color=\"\(xmlEscaped(color))\""
            }
            let content = source.substring(with: NSRange(location: start, length: end - start))
            return content.components(separatedBy: "\n").map { "<Text\(attributes)>\(xmlEscaped($0))</Text>" }.joined(separator: "<LineBreak/>")
        }.joined()
    }

    private static func stripPrefix(
        _ value: String,
        prefixes: [String]
    ) -> String {
        for prefix in prefixes where value.hasPrefix(prefix) {
            return String(value.dropFirst(prefix.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    fileprivate static func xmlEscaped(_ value: String) -> String {
        let validScalars = value.unicodeScalars.filter { scalar in
            scalar.value == 0x9
                || scalar.value == 0xA
                || scalar.value == 0xD
                || (0x20...0xD7FF).contains(scalar.value)
                || (0xE000...0xFFFD).contains(scalar.value)
                || (0x10000...0x10FFFF).contains(scalar.value)
        }
        return String(String.UnicodeScalarView(validScalars))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

/// The actual menu/export boundary, shared by the view and editor integration
/// tests. All mutation happens before the save panel receives immutable XML.
@MainActor
enum FinalDraftEditorExport {
    static func prepare(session: ScreenplayStudioSession) throws -> String {
        guard session.isCurrentDocument, !session.editor.hasMarkedText,
              let text = session.editor.flushEditing(), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("请在当前剧本完成输入后再导出。")
        }
        let workspace = session.workspace
        // Retain the author's already typed text and its element choices
        // even if reconciling export metadata cannot subsequently be saved.
        session.project.screenplayText = text
        session.project.currentEpisode?.bodyText = text
        try session.modelContext.save()
        let records = workspace.sceneRecordsData
        let metadata = workspace.metadataData
        let activeID = workspace.activeSceneID
        let activeIndex = workspace.activeSceneIndex
        do {
            let ids = FinalDraftXMLExporter.reconcileSceneIDs(text: text, workspace: workspace)
            let xml = FinalDraftXMLExporter.xml(title: session.project.title, screenplayText: text,
                paragraphAssignments: workspace.documentElementAssignments, elementStyles: workspace.elementStyles,
                options: session.documentOptions, productionOptions: session.productionOptions, sceneIDs: ids,
                preservesLiteralText: session.project.currentEpisode?.sourceFormat.preservesLiteralText == true)
            _ = try FinalDraftXMLImporter.parse(xml: xml)
            try session.modelContext.save()
            return xml
        } catch {
            workspace.sceneRecordsData = records; workspace.metadataData = metadata
            workspace.activeSceneID = activeID; workspace.activeSceneIndex = activeIndex
            throw error
        }
    }
}

enum FinalDraftXMLImporter {
    private struct Span {
        var range: NSRange
        var revisionID: String?
        var color: String?
    }

    private struct ImportedParagraph {
        var type: FountainElementType
        var text = ""
        var spans: [Span] = []
        var sceneNumber: String?
        var unsupportedStyle = false
    }

    static func parse(data: Data) throws -> FinalDraftImportResult {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else { throw parser.parserError ?? CocoaError(.fileReadCorruptFile) }
        guard !delegate.paragraphs.isEmpty else { throw CocoaError(.fileReadCorruptFile) }

        let family: Set<FountainElementType> = [.character, .parenthetical, .dialogue, .dualDialogue]
        var body = ""
        var ranges: [NSRange] = []
        var bodyLength = 0
        for (index, paragraph) in delegate.paragraphs.enumerated() {
            if index > 0 {
                let grouped = family.contains(delegate.paragraphs[index - 1].type) && family.contains(paragraph.type)
                let separator = grouped ? "\n" : "\n\n"
                body += separator
                bodyLength += separator.utf16.count
            }
            let start = bodyLength
            // Type information lives in assignments, so no Fountain marker is
            // injected into the author's FDX text and English headings stay English.
            let text = paragraph.type == .pageBreak ? "===" : paragraph.text
            body += text
            bodyLength += text.utf16.count
            ranges.append(NSRange(location: start, length: bodyLength - start))
        }
        let snapshots = FountainParser.paragraphs(in: body)
        var assignments: [ScreenplayParagraphElementAssignment] = []
        var numbers: [Int: String] = [:]
        let nonemptyOffsets = Dictionary(uniqueKeysWithValues: snapshots.filter { !$0.trimmedText.isEmpty }
            .enumerated().map { ($0.element.index, $0.offset) })
        var production = delegate.productionOptions ?? .standard
        if !delegate.revisions.isEmpty {
            // Our own metadata keeps stable revision UUIDs; external documents
            // get new UUIDs while their standard XML revision IDs are mapped below.
            if delegate.productionOptions == nil { production.revisionSets = delegate.revisions.map(\.set) }
            let active = delegate.revisions.firstIndex { $0.externalID == delegate.activeRevision }
            if let active, production.revisionSets.indices.contains(active) {
                production.activeRevisionSetID = production.revisionSets[active].id
            }
            production.revisionMode = delegate.revisionMode
            production.showPageColors = delegate.showPageColors
        }
        var revisionMarks: [ProductionRevisionMark] = []
        var colors: [ProductionColorMark] = []
        var snapshotCursor = 0
        for (index, paragraph) in delegate.paragraphs.enumerated() {
            let range = ranges[index]
            while snapshotCursor < snapshots.count && NSMaxRange(snapshots[snapshotCursor].utf16Range) <= range.location {
                snapshotCursor += 1
            }
            var cursor = snapshotCursor
            while cursor < snapshots.count && snapshots[cursor].utf16Range.location < NSMaxRange(range) {
                let snapshot = snapshots[cursor]
                assignments.append(ScreenplayParagraphElementAssignment(
                    paragraphIndex: snapshot.index, elementStyleID: styleID(for: paragraph.type),
                    textFingerprint: snapshot.trimmedText))
                if let number = paragraph.sceneNumber, let offset = nonemptyOffsets[snapshot.index],
                   numbers[offset] == nil { numbers[offset] = number }
                cursor += 1
            }
            snapshotCursor = cursor
            for span in paragraph.spans {
                let absolute = NSRange(location: range.location + span.range.location, length: span.range.length)
                if let external = span.revisionID, external != "0" {
                    if let offset = delegate.revisions.firstIndex(where: { $0.externalID == external }),
                       production.revisionSets.indices.contains(offset) {
                        revisionMarks.append(ProductionRevisionMark(range: ProductionTextRange(absolute),
                                                                   revisionSetID: production.revisionSets[offset].id))
                    } else {
                        delegate.loss.discardedRevisions.append("未找到修订集 \(external)，文字保留。")
                    }
                }
                if let color = span.color {
                    colors.append(ProductionColorMark(range: ProductionTextRange(absolute), textColorHex: color))
                }
            }
        }
        if !revisionMarks.isEmpty { production.revisionMarks = revisionMarks }
        if !colors.isEmpty { production.colorMarks = colors }
        var options = delegate.documentOptions
        let title = delegate.titleLines.joined(separator: "\n")
        if !title.isEmpty { options.titlePageText = title; options.titlePageEnabled = true }
        return FinalDraftImportResult(fountainText: body, paragraphAssignments: assignments,
            documentOptions: options, titlePageText: title, productionOptions: production,
            sceneNumbers: numbers, lossReport: delegate.loss, elementStyles: delegate.elementStyles)
    }

    static func parse(xml: String) throws -> FinalDraftImportResult {
        try parse(data: Data(xml.utf8))
    }

    private static func styleID(for type: FountainElementType) -> String {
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

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        struct Revision { var externalID: String; var set: ProductionRevisionSet }
        enum Destination { case body, title, header, footer, ignored }
        struct PendingParagraph {
            var value: ImportedParagraph
            var destination: Destination
            var alignment: String
            var isContainer = false
        }
        var paragraphs: [ImportedParagraph] = []
        var documentOptions = ScreenplayDocumentOptions()
        var productionOptions: ScreenplayProductionOptions?
        var titleLines: [String] = []
        var loss = FDXImportLossReport.empty
        var elementStyles = ScreenplayElementStyleDefinition.defaultStyles
        var revisions: [Revision] = []
        var activeRevision = "1"
        var revisionMode = false
        var showPageColors = true
        private var stack: [PendingParagraph] = []
        private var elements: [String] = []
        private var dualCues: [Int] = []
        private var inText = false
        private var textAttributes: [String: String] = [:]
        private var currentElementStyle: Int?
        private var simpleText = ""

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?, attributes a: [String: String] = [:]) {
            let name = elementName.lowercased()
            elements.append(name)
            let unsupported: [String: String] = [
                "scriptnote": "ScriptNote 批注未转换为正文；原始 FDX 已另存。",
                "tagdata": "制作标签未转换；原始 FDX 已另存。",
                "lockedpages": "外部锁定页未转换；原始 FDX 已另存。"
            ]
            if let warning = unsupported[name], !loss.degradedParagraphs.contains(warning) { loss.degradedParagraphs.append(warning) }
            if name == "dualdialogue" {
                if !stack.isEmpty { stack[stack.count - 1].isContainer = true }
                dualCues.append(0)
                return
            }
            if name == "text" { inText = true; textAttributes = a; return }
            if name == "linebreak", !stack.isEmpty {
                stack[stack.count - 1].value.text += "\n"
                return
            }
            if name == "dynamiclabel", !stack.isEmpty, a["Type"] == "Page #" {
                stack[stack.count - 1].value.text += "{page}"
            }
            if name == "storymentormetadata" {
                if let raw = a["options"], let data = Data(base64Encoded: raw),
                   let value = try? JSONDecoder().decode(ScreenplayDocumentOptions.self, from: data) { documentOptions = value }
                if let raw = a["production"], let data = Data(base64Encoded: raw) {
                    productionOptions = try? JSONDecoder().decode(ScreenplayProductionOptions.self, from: data)
                }
            }
            if name == "pagelayout" {
                if let n = a["TopMargin"].flatMap(Double.init) { documentOptions.marginTop = n }
                if let n = a["BottomMargin"].flatMap(Double.init) { documentOptions.marginBottom = n }
                if let n = a["LeftMargin"].flatMap(Double.init) { documentOptions.marginLeft = n }
                if let n = a["RightMargin"].flatMap(Double.init) { documentOptions.marginRight = n }
                if let n = a["HeaderMargin"].flatMap(Double.init) { documentOptions.headerDistance = n }
                if let n = a["FooterMargin"].flatMap(Double.init) { documentOptions.footerDistance = n }
                documentOptions.smartQuotes = a["UsesSmartQuotes"] == "Yes"
                documentOptions.breakAtSentences = a["BreakDialogueAndActionAtSentences"] == "Yes"
            }
            if name == "pagesize" {
                if let n = a["Width"].flatMap(Double.init), n > 0 { documentOptions.pageWidth = n * 72 }
                if let n = a["Height"].flatMap(Double.init), n > 0 { documentOptions.pageHeight = n * 72 }
                documentOptions.paperType = abs(documentOptions.pageWidth - 612) < 0.1 && abs(documentOptions.pageHeight - 792) < 0.1 ? "US Letter" : "自定义"
            }
            if name == "headerandfooter" {
                documentOptions.showHeader = a["HeaderVisible"] == "Yes"
                documentOptions.showFooter = a["FooterVisible"] == "Yes"
                documentOptions.showHeaderOnFirstPage = a["HeaderFirstPage"] == "Yes"
                documentOptions.showFooterOnFirstPage = a["FooterFirstPage"] == "Yes"
                documentOptions.firstPageNumber = Int(a["StartingPage"] ?? "1") ?? 1
                documentOptions.headerLeft = ""; documentOptions.headerCenter = ""; documentOptions.headerRight = ""
                documentOptions.footerLeft = ""; documentOptions.footerCenter = ""; documentOptions.footerRight = ""
            }
            if name == "dialoguebreaks" {
                documentOptions.automaticMores = a["BottomOfPage"] == "Yes"
                documentOptions.automaticContinueds = a["TopOfNext"] == "Yes"
                documentOptions.automaticCharacterContinueds = a["AutomaticCharacterContinueds"] == "Yes"
                if let text = a["DialogueBottom"] { documentOptions.moreText = text }
                if let text = a["DialogueTop"] { documentOptions.continuedText = text }
            }
            if name == "revisions" {
                activeRevision = a["ActiveSet"] ?? "1"
                revisionMode = a["RevisionMode"] == "Yes"
                showPageColors = a["ShowPageColor"] != "No"
            }
            if name == "revision", let external = a["ID"] {
                var set = ProductionRevisionSet(name: a["Name"] ?? "修订 \(external)")
                set.mark = a["Mark"] ?? "*"
                set.textColorHex = color(a["Color"]) ?? "#000000"
                set.pageColorHex = color(a["PageColor"]) ?? ""
                set.isFullDraft = a["FullRevision"] == "Yes"
                revisions.append(Revision(externalID: external, set: set))
            }
            if name == "elementsettings" {
                let type = classify(a["Type"] ?? "")
                currentElementStyle = elementStyles.firstIndex { $0.id == styleID(for: type) }
            }
            if let index = currentElementStyle {
                if name == "fontspec" {
                    if let font = a["Font"] { elementStyles[index].fontName = font }
                    if let size = a["Size"].flatMap(Double.init), size > 0 { elementStyles[index].fontSize = size }
                    let style = a["Style"] ?? ""
                    elementStyles[index].isBold = style.contains("Bold")
                    elementStyles[index].isItalic = style.contains("Italic")
                    elementStyles[index].isUppercase = style.contains("AllCaps")
                }
                if name == "paragraphspec" {
                    elementStyles[index].alignment = ScreenplayElementTextAlignment(rawValue: (a["Alignment"] ?? "Left").lowercased()) ?? .left
                    if let n = a["LeftIndent"].flatMap(Double.init) { elementStyles[index].leftIndentInches = n }
                    if let n = a["RightIndent"].flatMap(Double.init) { elementStyles[index].rightBoundaryInches = n }
                    if let n = a["SpaceBefore"].flatMap(Double.init) { elementStyles[index].spacingBefore = n }
                    if let n = a["SpaceAfter"].flatMap(Double.init) { elementStyles[index].spacingAfter = n }
                    if let n = a["Spacing"].flatMap(Double.init), n > 0 { elementStyles[index].lineSpacing = n }
                }
            }
            if name == "sceneproperties", !stack.isEmpty {
                stack[stack.count - 1].value.sceneNumber = a["Number"] ?? a["SceneNumber"]
            }
            if name == "targetscriptlength" || ["character", "extension", "sceneintro", "location", "timeofday", "transition"].contains(name) {
                simpleText = ""
            }
            guard name == "paragraph" else { return }
            let isBody = elements.count >= 3 && elements[0] == "finaldraft" && elements[1] == "content"
                && elements.dropFirst(2).allSatisfy { $0 == "paragraph" || $0 == "dualdialogue" }
            let destination: Destination = elements.contains("titlepage") ? .title
                : elements.contains("header") ? .header : elements.contains("footer") ? .footer : isBody ? .body : .ignored
            var type = destination == .body ? classify(a["Type"] ?? "") : .general
            if type == .character, !dualCues.isEmpty {
                if dualCues[dualCues.count - 1] == 1 { type = .dualDialogue }
                dualCues[dualCues.count - 1] += 1
            }
            stack.append(PendingParagraph(value: ImportedParagraph(type: type), destination: destination,
                                          alignment: a["Alignment"] ?? "Right"))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            simpleText += string
            guard inText, !stack.isEmpty else { return }
            let index = stack.count - 1
            let start = stack[index].value.text.utf16.count
            stack[index].value.text += string
            let revision = textAttributes["RevisionID"]
            let color = color(textAttributes["Color"])
            if revision != nil || color != nil {
                stack[index].value.spans.append(Span(range: NSRange(location: start, length: string.utf16.count),
                                                     revisionID: revision, color: color))
            }
            let style = textAttributes["Style"] ?? ""
            if style.contains("Bold") || style.contains("Italic") || style.contains("Underline") || style.contains("Strikeout") {
                stack[index].value.unsupportedStyle = true
            }
            if style.localizedCaseInsensitiveContains("revision"), revision == nil {
                loss.discardedRevisions.append("没有 RevisionID 的修订样式无法匹配修订集，文字保留。")
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let name = elementName.lowercased()
            defer { if !elements.isEmpty { elements.removeLast() } }
            if name == "text" { inText = false; textAttributes = [:] }
            if name == "dualdialogue" {
                if let count = dualCues.popLast(), count != 2 { loss.discardedDualDialogue.append("双人对白含 \(count) 个人物块，请核对配对。") }
            }
            if name == "elementsettings" { currentElementStyle = nil }
            if name == "targetscriptlength", let length = Int(simpleText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                documentOptions.targetScriptLength = length
            }
            if elements.contains("smarttype") {
                let keys = ["character": "characters", "extension": "extensions", "sceneintro": "intExt",
                            "location": "locations", "timeofday": "times", "transition": "transitions"]
                if let key = keys[name] {
                    let value = simpleText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { documentOptions.smartTypeEntries[key, default: []].append(value) }
                }
            }
            guard name == "paragraph", let paragraph = stack.popLast(), !paragraph.isContainer else { return }
            let value = paragraph.value
            switch paragraph.destination {
            case .body:
                guard !value.text.isEmpty || value.type == .pageBreak else { return }
                if value.unsupportedStyle {
                    loss.degradedParagraphs.append("局部粗体、斜体、下划线或删除线未保留：\(value.text.prefix(40))")
                }
                paragraphs.append(value)
            case .title:
                titleLines.append(value.text)
            case .header:
                switch paragraph.alignment.lowercased() {
                case "left": documentOptions.headerLeft += value.text
                case "center": documentOptions.headerCenter += value.text
                default: documentOptions.headerRight += value.text
                }
            case .footer:
                switch paragraph.alignment.lowercased() {
                case "left": documentOptions.footerLeft += value.text
                case "center": documentOptions.footerCenter += value.text
                default: documentOptions.footerRight += value.text
                }
            case .ignored:
                break
            }
        }

        private func color(_ raw: String?) -> String? {
            guard let raw else { return nil }
            let value = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
            guard value.allSatisfy(\.isHexDigit) else { return nil }
            if value.count == 6 { return "#" + value.uppercased() }
            if value.count == 12 {
                let bytes = Array(value)
                return "#" + String([bytes[0], bytes[1], bytes[4], bytes[5], bytes[8], bytes[9]]).uppercased()
            }
            return nil
        }

        private func classify(_ raw: String) -> FountainElementType {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "-", with: " ")
            switch value {
            case "", "general": return .general
            case "scene heading", "sceneheading": return .sceneHeading
            case "action": return .action
            case "character": return .character
            case "parenthetical": return .parenthetical
            case "dialogue": return .dialogue
            case "dual dialogue", "dualdialogue": return .dualDialogue
            case "transition": return .transition
            case "shot": return .shot
            case "lyrics", "lyric": return .lyrics
            case "section", "section heading", "sectionheading": return .section
            case "synopsis": return .synopsis
            case "note", "notes": return .note
            case "page break", "pagebreak": return .pageBreak
            default:
                if !loss.unrecognizedTypes.contains(raw) { loss.unrecognizedTypes.append(raw) }
                return .general
            }
        }
    }
}
