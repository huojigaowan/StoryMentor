import Foundation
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

    init(fountainText: String, paragraphAssignments: [ScreenplayParagraphElementAssignment], documentOptions: ScreenplayDocumentOptions = ScreenplayDocumentOptions(), titlePageText: String = "", productionOptions: ScreenplayProductionOptions? = nil, sceneNumbers: [Int: String] = [:], lossReport: FDXImportLossReport = .empty) {
        self.fountainText = fountainText; self.paragraphAssignments = paragraphAssignments
        self.documentOptions = documentOptions; self.titlePageText = titlePageText; self.productionOptions = productionOptions; self.sceneNumbers = sceneNumbers
        self.lossReport = lossReport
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

    /// Decodes the document into editable Fountain text and explicit element
    /// assignments. Reading never goes through the document type: importers
    /// read FDX bytes directly and call `FinalDraftXMLImporter.parse(data:)`.
    @MainActor
    func importResult() throws -> FinalDraftImportResult {
        try FinalDraftXMLImporter.parse(data: data)
    }
}

enum FinalDraftXMLExporter {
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
        sceneIDs: [String] = []
    ) -> String {
        let standardized = FountainParser.standardizingSceneFlow(
            in: screenplayText
        )
        let paragraphs = FountainParser.paragraphs(in: standardized)
        let contentStart = paragraphs.firstIndex {
            !$0.trimmedText.isEmpty
        } ?? paragraphs.startIndex
        var sceneNumberIndex = 0
        var bodyXMLs: [String] = []
        var dualDialogueBuffer: [String] = []
        var cueNames: [String] = []
        var locations: [String] = []
        
        for paragraph in paragraphs[contentStart...] {
            let sceneNumber: String? = {
                guard paragraph.inferredType == .sceneHeading else { return nil }
                defer { sceneNumberIndex += 1 }
                guard sceneIDs.indices.contains(sceneNumberIndex), let productionOptions else { return nil }
                return productionOptions.sceneNumbers[sceneIDs[sceneNumberIndex]]
            }()
            let explicit = explicitType(
                for: paragraph,
                assignments: paragraphAssignments,
                styles: elementStyles
            )
            guard let xml = paragraphXML(
                paragraph,
                explicitType: explicit,
                sceneNumber: sceneNumber
            ) else { continue }
            switch explicit ?? paragraph.inferredType {
            case .character, .dualDialogue:
                let name = FountainParser.strippedCharacterCueName(paragraph.trimmedText)
                if !name.isEmpty { cueNames.append(name) }
            case .sceneHeading:
                if let place = ScreenplaySmartType.location(inHeading: paragraph.trimmedText) { locations.append(place) }
            default:
                break
            }
            
            if explicit == .dualDialogue {
                dualDialogueBuffer.append(xml)
            } else {
                if !dualDialogueBuffer.isEmpty {
                    bodyXMLs.append("    <DualDialogue>\n\(dualDialogueBuffer.joined(separator: "\n"))\n    </DualDialogue>")
                    dualDialogueBuffer.removeAll()
                }
                bodyXMLs.append(xml)
            }
        }
        if !dualDialogueBuffer.isEmpty {
            bodyXMLs.append("    <DualDialogue>\n\(dualDialogueBuffer.joined(separator: "\n"))\n    </DualDialogue>")
        }
        let body = bodyXMLs.joined(separator: "\n")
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

    private static func pageLayoutXML(_ o: ScreenplayDocumentOptions) -> String { "<PageLayout BackgroundColor=\"#FFFFFFFFFFFF\" BottomMargin=\"\(Int(o.marginBottom))\" BreakDialogueAndActionAtSentences=\"\(o.breakAtSentences ? "Yes" : "No")\" DocumentLeading=\"\(o.lineSpacing)\" FooterMargin=\"\(Int(o.footerDistance))\" ForegroundColor=\"#000000000000\" HeaderMargin=\"\(Int(o.headerDistance))\" InvisiblesColor=\"#808080808080\" TopMargin=\"\(Int(o.marginTop))\" UsesSmartQuotes=\"\(o.smartQuotes ? "Yes" : "No")\"><PageSize Height=\"\(String(format: "%.2f", o.pageHeight / 72))\" Width=\"\(String(format: "%.2f", o.pageWidth / 72))\"/></PageLayout>" }
    private static func headerFooterXML(_ o: ScreenplayDocumentOptions) -> String { "<HeaderAndFooter FooterFirstPage=\"\(o.showFooterOnFirstPage ? "Yes" : "No")\" FooterVisible=\"\(o.showFooter ? "Yes" : "No")\" HeaderFirstPage=\"\(o.showHeaderOnFirstPage ? "Yes" : "No")\" HeaderVisible=\"\(o.showHeader ? "Yes" : "No")\" StartingPage=\"\(o.firstPageNumber)\"><Header><Paragraph Alignment=\"Right\"><DynamicLabel Type=\"Page #\"/><Text>\(xmlEscaped(o.headerRight))</Text></Paragraph></Header><Footer><Paragraph Alignment=\"Right\"><Text>\(xmlEscaped(o.footerRight))</Text></Paragraph></Footer></HeaderAndFooter>" }
    private static func uniqued(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0.uppercased()).inserted }
    }

    private static func smartTypeXML(_ o: ScreenplayDocumentOptions) -> String { let e=o.smartTypeEntries; func items(_ key:String,_ tag:String)->String { (e[key] ?? []).map{"<\(tag)>\(xmlEscaped($0))</\(tag)>"}.joined() }; return "<SmartType><Characters>\(items("characters","Character"))</Characters><Extensions>\(items("extensions","Extension"))</Extensions><SceneIntros>\(items("intExt","SceneIntro"))</SceneIntros><Locations>\(items("locations","Location"))</Locations><TimesOfDay>\(items("times","TimeOfDay"))</TimesOfDay><Transitions>\(items("transitions","Transition"))</Transitions></SmartType>" }
    private static func continuedsXML(_ o: ScreenplayDocumentOptions) -> String { "<MoresAndContinueds><DialogueBreaks AutomaticCharacterContinueds=\"\(o.automaticContinueds ? "Yes" : "No")\" BottomOfPage=\"\(o.automaticMores ? "Yes" : "No")\" DialogueBottom=\"\(xmlEscaped(o.moreText))\" DialogueTop=\"\(xmlEscaped(o.continuedText))\" TopOfNext=\"\(o.automaticMores ? "Yes" : "No")\"/><SceneBreaks ContinuedNumber=\"\(o.continuedPageNumbers ? "Yes" : "No")\" SceneBottom=\"(CONTINUED)\" SceneTop=\"CONTINUED:\"/></MoresAndContinueds>" }
    private static func revisionsXML(_ p: ScreenplayProductionOptions?) -> String { guard let p else { return "<Revisions/>" }; let rs=p.revisionSets.enumerated().map { i,r in "<Revision ID=\"\(i+1)\" Name=\"\(xmlEscaped(r.name))\" Mark=\"*\" FullRevision=\"No\"/>" }.joined(); return "<Revisions ActiveSet=\"1\" RevisionMode=\"\(p.revisionMode ? "Yes" : "No")\" ShowPageColor=\"\(p.showPageColors ? "Yes" : "No")\">\(rs)</Revisions>" }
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
        sceneNumber: String? = nil
    ) -> String? {
        var text = paragraph.trimmedText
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

        guard !text.isEmpty else { return nil }
        let scene = explicitType == .sceneHeading ? "<SceneProperties Length=\"0/8\" Page=\"1\" Title=\"\"\(sceneNumber.map { " Number=\"\($0)\"" } ?? "")/>" : ""
        let textXML = text.components(separatedBy: "\n").map { xmlEscaped($0) }.joined(separator: "</Text><LineBreak/><Text>")
        return "    <Paragraph Type=\"\(type)\">\(scene)<Text>\(textXML)</Text></Paragraph>"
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

enum FinalDraftXMLImporter {
    private struct ImportedParagraph {
        let type: FountainElementType
        let text: String
    }

    static func parse(data: Data) throws -> FinalDraftImportResult {
        let delegate = ParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw parser.parserError ?? CocoaError(.fileReadCorruptFile)
        }

        let imported = delegate.paragraphs
        guard !imported.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let dialogueGroupTypes: Set<FountainElementType> = [.character, .parenthetical, .dialogue, .dualDialogue]
        var rendered: [String] = []
        for (index, item) in imported.enumerated() {
            if index > 0 {
                // 人物/括注/对白组内必须单换行连成一个对白块，空行会让
                // Fountain 推断把台词降级成动作元素。
                let grouped = dialogueGroupTypes.contains(imported[index - 1].type)
                    && dialogueGroupTypes.contains(item.type)
                rendered.append(grouped ? "\n" : "\n\n")
            }
            rendered.append(fountainLine(type: item.type, text: item.text))
        }
        let fountainText = rendered.joined()
        let snapshots = FountainParser.paragraphs(in: fountainText)
            .filter { !$0.trimmedText.isEmpty }
        let assignments = zip(snapshots, imported).map { paragraph, item in
            ScreenplayParagraphElementAssignment(
                paragraphIndex: paragraph.index,
                elementStyleID: styleID(for: item.type),
                textFingerprint: paragraph.trimmedText
            )
        }
        return FinalDraftImportResult(
            fountainText: fountainText,
            paragraphAssignments: Array(assignments),
            documentOptions: delegate.documentOptions,
            titlePageText: delegate.titlePageText,
            productionOptions: delegate.productionOptions,
            sceneNumbers: delegate.sceneNumbers,
            lossReport: delegate.loss
        )
    }

    static func parse(xml: String) throws -> FinalDraftImportResult {
        guard let data = xml.data(using: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try parse(data: data)
    }

    private static func fountainLine(
        type: FountainElementType,
        text rawText: String
    ) -> String {
        let text = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .general: return ":: \(text)"
        case .sceneHeading:
            return FountainParser.localizedSceneHeading(text) ?? text
        case .action, .dialogue: return text
        case .character:
            return text.hasPrefix("@") ? String(text.dropFirst()) : text
        case .parenthetical:
            if text.hasPrefix("(") || text.hasPrefix("（") { return text }
            return "(\(text))"
        case .dualDialogue:
            let cue = text.trimmingCharacters(
                in: CharacterSet(charactersIn: "@^ ")
            )
            return "\(cue) ^"
        case .transition: return text.hasPrefix(">") ? text : ">\(text)"
        case .shot: return ">> \(text)"
        case .lyrics: return "~\(text)"
        case .section: return "# \(text)"
        case .synopsis: return "= \(text)"
        case .note: return text.hasPrefix("[[") ? text : "[[\(text)]]"
        case .pageBreak: return "==="
        }
    }

    private static func styleID(for type: FountainElementType) -> String {
        switch type {
        case .general: return ScreenplayElementStyleID.general
        case .sceneHeading: return ScreenplayElementStyleID.sceneHeading
        case .action: return ScreenplayElementStyleID.action
        case .character: return ScreenplayElementStyleID.character
        case .parenthetical: return ScreenplayElementStyleID.parenthetical
        case .dialogue: return ScreenplayElementStyleID.dialogue
        case .dualDialogue: return ScreenplayElementStyleID.dualDialogue
        case .transition: return ScreenplayElementStyleID.transition
        case .shot: return ScreenplayElementStyleID.shot
        case .lyrics: return ScreenplayElementStyleID.lyrics
        case .section: return ScreenplayElementStyleID.section
        case .synopsis: return ScreenplayElementStyleID.synopsis
        case .note: return ScreenplayElementStyleID.note
        case .pageBreak: return ScreenplayElementStyleID.pageBreak
        }
    }

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        var paragraphs: [ImportedParagraph] = []
        var documentOptions = ScreenplayDocumentOptions()
        var productionOptions: ScreenplayProductionOptions?
        var sceneNumbers: [Int: String] = [:]
        var titlePageText = ""
        var loss = FDXImportLossReport.empty
        private var currentType: FountainElementType?
        private var currentText = ""
        private var pendingUnrecognized: String?
        private var paragraphSawRevision = false
        private var titlePageDepth = 0
        private var titleParagraph = false
        private var sceneNumber: String?
        private var headerDepth = 0
        private var footerDepth = 0

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if elementName.caseInsensitiveCompare("TitlePage") == .orderedSame {
                titlePageDepth += 1
            }
            if elementName.caseInsensitiveCompare("DualDialogue") == .orderedSame {
                return
            }
            if elementName.caseInsensitiveCompare("Text") == .orderedSame {
                let style = (attributeDict["Style"] ?? "") + (attributeDict["AdornmentStyle"] ?? "")
                if currentType != nil,
                   style.range(of: "revision", options: .caseInsensitive) != nil {
                    paragraphSawRevision = true
                }
            }
            if elementName.caseInsensitiveCompare("StoryMentorMetadata") == .orderedSame {
                if let raw = attributeDict["options"], let data = Data(base64Encoded: raw), let value = try? JSONDecoder().decode(ScreenplayDocumentOptions.self, from: data) { documentOptions = value }
                if let raw = attributeDict["production"], let data = Data(base64Encoded: raw) { productionOptions = try? JSONDecoder().decode(ScreenplayProductionOptions.self, from: data) }
            }
            if elementName.caseInsensitiveCompare("PageLayout") == .orderedSame {
                if let v = attributeDict["TopMargin"].flatMap(Double.init) { documentOptions.marginTop = v }
                if let v = attributeDict["BottomMargin"].flatMap(Double.init) { documentOptions.marginBottom = v }
                if let v = attributeDict["HeaderMargin"].flatMap(Double.init) { documentOptions.headerDistance = v }
                if let v = attributeDict["FooterMargin"].flatMap(Double.init) { documentOptions.footerDistance = v }
                documentOptions.smartQuotes = attributeDict["UsesSmartQuotes"] == "Yes"
                documentOptions.breakAtSentences = attributeDict["BreakDialogueAndActionAtSentences"] == "Yes"
            }
            if elementName.caseInsensitiveCompare("PageSize") == .orderedSame {
                if let v = attributeDict["Width"].flatMap(Double.init) { documentOptions.pageWidth = v * 72 }
                if let v = attributeDict["Height"].flatMap(Double.init) { documentOptions.pageHeight = v * 72 }
            }
            if elementName.caseInsensitiveCompare("HeaderAndFooter") == .orderedSame {
                documentOptions.showHeader = attributeDict["HeaderVisible"] == "Yes"
                documentOptions.showHeaderOnFirstPage = attributeDict["HeaderFirstPage"] == "Yes"
                documentOptions.showFooter = attributeDict["FooterVisible"] == "Yes"
                documentOptions.showFooterOnFirstPage = attributeDict["FooterFirstPage"] == "Yes"
                documentOptions.firstPageNumber = Int(attributeDict["StartingPage"] ?? "1") ?? 1
            }
            if elementName.caseInsensitiveCompare("Header") == .orderedSame { headerDepth += 1; documentOptions.headerRight = "" }
            if elementName.caseInsensitiveCompare("Footer") == .orderedSame { footerDepth += 1; documentOptions.footerRight = "" }
            if elementName.caseInsensitiveCompare("SceneProperties") == .orderedSame { sceneNumber = attributeDict["Number"] ?? attributeDict["SceneNumber"] }
            if currentType != nil,
               elementName.caseInsensitiveCompare("LineBreak") == .orderedSame {
                currentText.append("\n")
                return
            }
            guard elementName.caseInsensitiveCompare("Paragraph") == .orderedSame else {
                return
            }
            currentText = ""
            titleParagraph = titlePageDepth > 0
            paragraphSawRevision = false
            pendingUnrecognized = nil
            let rawType = attributeDict["Type"] ?? ""
            let classified = classify(rawType)
            let inChrome = titleParagraph || headerDepth > 0 || footerDepth > 0
            currentType = inChrome ? nil : classified.type
            if !inChrome, let unknown = classified.unrecognized {
                if !loss.unrecognizedTypes.contains(unknown) {
                    loss.unrecognizedTypes.append(unknown)
                }
                pendingUnrecognized = unknown
            }
            sceneNumber = nil
        }


        func parser(
            _ parser: XMLParser,
            foundCharacters string: String
        ) {
            if titleParagraph { currentText += string; return }
            if headerDepth > 0 { documentOptions.headerRight += string; return }
            if footerDepth > 0 { documentOptions.footerRight += string; return }
            guard currentType != nil else { return }
            currentText += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if elementName.caseInsensitiveCompare("DualDialogue") == .orderedSame {
                loss.discardedDualDialogue.append("双对白并排被拆成顺序段落")
            }
            if elementName.caseInsensitiveCompare("Paragraph") == .orderedSame {
                if titleParagraph, !currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { titlePageText += currentText + "\n" }
                if let currentType {
                    if let pendingUnrecognized {
                        let snippet = currentText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
                        loss.degradedParagraphs.append("Type=\(pendingUnrecognized) 降级为\(currentType.rawValue)：\(snippet)")
                    }
                    if currentType == .sceneHeading, let sceneNumber { sceneNumbers[paragraphs.count] = sceneNumber }
                    paragraphs.append(
                        ImportedParagraph(
                            type: currentType,
                            text: currentText
                        )
                    )
                }
                if paragraphSawRevision {
                    let snippet = currentText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
                    loss.discardedRevisions.append("修订标记丢弃，正文保留：\(snippet)")
                }
                currentType = nil
                currentText = ""
                titleParagraph = false
                paragraphSawRevision = false
                pendingUnrecognized = nil
            }
            if elementName.caseInsensitiveCompare("TitlePage") == .orderedSame {
                titlePageDepth = max(titlePageDepth - 1, 0)
            }
            if elementName.caseInsensitiveCompare("Header") == .orderedSame { headerDepth = max(0, headerDepth - 1); if !currentText.isEmpty { documentOptions.headerRight = currentText.trimmingCharacters(in: .whitespacesAndNewlines) } }
            if elementName.caseInsensitiveCompare("Footer") == .orderedSame { footerDepth = max(0, footerDepth - 1); if !currentText.isEmpty { documentOptions.footerRight = currentText.trimmingCharacters(in: .whitespacesAndNewlines) } }
        }

        private func classify(_ rawValue: String) -> (type: FountainElementType, unrecognized: String?) {
            let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed
                .lowercased()
                .replacingOccurrences(of: "-", with: " ")
            switch value {
            case "general": return (.general, nil)
            case "scene heading", "sceneheading": return (.sceneHeading, nil)
            case "action": return (.action, nil)
            case "character": return (.character, nil)
            case "parenthetical": return (.parenthetical, nil)
            case "dialogue": return (.dialogue, nil)
            case "dual dialogue", "dualdialogue": return (.dualDialogue, nil)
            case "transition": return (.transition, nil)
            case "shot": return (.shot, nil)
            case "lyrics", "lyric": return (.lyrics, nil)
            case "section", "section heading", "sectionheading": return (.section, nil)
            case "synopsis": return (.synopsis, nil)
            case "note", "notes": return (.note, nil)
            case "page break", "pagebreak": return (.pageBreak, nil)
            case "": return (.general, nil)
            default: return (.general, trimmed)
            }
        }
    }
}
