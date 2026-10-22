import AppKit
import Foundation

/// 征稿版剧本的 Word 文件。每种元素是一个 Word 段落样式（场景标题、动作、人物、
/// 对白……），版式写在样式里，在 Word 里改一种元素就改了它的全部段落；作品名用
/// “标题”样式，每集用“标题 1”，导航窗格里列出各集。双人对白是无框线的两栏表格。
/// 页码在右上角，第一页不印，和打印版一样。
enum ScreenplaySubmissionDocx {
    static func data(_ layout: ScreenplaySubmission.Layout) -> Data {
        var writer = Writer(layout: layout)
        return writer.archive()
    }

    private struct Writer {
        typealias Paragraph = ScreenplaySubmission.Paragraph

        let layout: ScreenplaySubmission.Layout
        /// 每种元素样式在 Word 里的样式：ID、名字和版式（这种元素第一段的版式）。
        private var elementStyles: [(key: String, id: String, name: String, base: Paragraph)] = []

        init(layout: ScreenplaySubmission.Layout) {
            self.layout = layout
        }

        mutating func archive() -> Data {
            let body = bodyXML()
            var zip = LibraryZipWriter()
            zip.add("[Content_Types].xml", text: Self.contentTypes)
            zip.add("_rels/.rels", text: Self.packageRelationships)
            zip.add("docProps/core.xml", text: coreProperties())
            zip.add("word/document.xml", text: Self.documentXML(body: body + sectionXML()))
            zip.add("word/styles.xml", text: stylesXML())
            zip.add("word/settings.xml", text: Self.settingsXML)
            zip.add("word/header1.xml", text: headerXML())
            zip.add("word/_rels/document.xml.rels", text: Self.documentRelationships)
            return zip.finish()
        }

        // MARK: Body

        private mutating func bodyXML() -> String {
            // Each element's style takes the look of its paragraphs outside a
            // dual dialogue's columns, when it has some.
            for case .paragraph(let paragraph) in layout.items { _ = styleID(for: paragraph) }
            var xml = ""
            var endsWithTable = false
            for item in layout.items {
                switch item {
                case .paragraph(let paragraph):
                    xml += paragraphXML(paragraph)
                    endsWithTable = false
                case .dual(let left, let right, let startsPage):
                    if startsPage {
                        xml += "<w:p><w:pPr><w:pageBreakBefore/><w:spacing w:before=\"0\" w:after=\"0\" w:line=\"240\" "
                            + "w:lineRule=\"auto\"/><w:rPr><w:sz w:val=\"2\"/></w:rPr></w:pPr></w:p>"
                    }
                    xml += dualXML(left: left, right: right)
                    endsWithTable = true
                }
            }
            // Word wants a paragraph between the last table and the section's end.
            if endsWithTable || xml.isEmpty { xml += "<w:p/>" }
            return xml
        }

        private mutating func paragraphXML(_ paragraph: Paragraph) -> String {
            let style = styleID(for: paragraph)
            let base = baseParagraph(for: paragraph, styleID: style)
            var properties = "<w:pStyle w:val=\"\(style)\"/>"
            if paragraph.keepsWithNext != (base?.keepsWithNext ?? false) {
                properties += paragraph.keepsWithNext ? "<w:keepNext/>" : "<w:keepNext w:val=\"0\"/>"
            }
            if paragraph.startsPage { properties += "<w:pageBreakBefore/>" }
            let spacing = base.map { Self.sameSpacing($0, paragraph) } ?? false
            if !spacing {
                properties += "<w:spacing w:before=\"\(Self.twips(paragraph.spacingBefore))\" "
                    + "w:after=\"\(Self.twips(paragraph.spacingAfter))\"/>"
            }
            let indent = base.map { Self.sameIndent($0, paragraph) } ?? false
            if !indent {
                properties += "<w:ind w:left=\"\(Self.twips(paragraph.leftIndent))\" "
                    + "w:right=\"\(Self.twips(paragraph.rightIndent))\"/>"
            }
            let alignment = base.map { $0.alignment == paragraph.alignment } ?? false
            if !alignment {
                properties += "<w:jc w:val=\"\(Self.justification(paragraph.alignment))\"/>"
            }
            let sameRun = base.map { Self.sameRun($0, paragraph) } ?? false
            return "<w:p><w:pPr>\(properties)</w:pPr>" + runs(paragraph.text, properties: sameRun ? "" : runProperties(paragraph))
                + "</w:p>"
        }

        /// 双人对白：两栏各占一半，中间留出空白，整行不跨页。
        private mutating func dualXML(left: [Paragraph], right: [Paragraph]) -> String {
            let gap = Self.twips(ScreenplaySubmission.Layout.dualGap)
            let total = Self.twips(layout.columnWidth)
            let half = (total - gap) / 2
            func cell(_ paragraphs: [Paragraph], margin: String) -> String {
                var xml = "<w:tc><w:tcPr><w:tcW w:w=\"\(half + gap / 2)\" w:type=\"dxa\"/><w:tcMar>\(margin)</w:tcMar></w:tcPr>"
                xml += paragraphs.isEmpty ? "<w:p/>" : paragraphs.map { paragraphXML($0) }.joined()
                return xml + "</w:tc>"
            }
            let none = "<w:top w:val=\"nil\"/><w:left w:val=\"nil\"/><w:bottom w:val=\"nil\"/><w:right w:val=\"nil\"/>"
                + "<w:insideH w:val=\"nil\"/><w:insideV w:val=\"nil\"/>"
            var xml = "<w:tbl><w:tblPr><w:tblW w:w=\"\(total)\" w:type=\"dxa\"/><w:tblInd w:w=\"0\" w:type=\"dxa\"/>"
                + "<w:tblBorders>\(none)</w:tblBorders><w:tblLayout w:type=\"fixed\"/>"
                + "<w:tblCellMar><w:left w:w=\"0\" w:type=\"dxa\"/><w:right w:w=\"0\" w:type=\"dxa\"/></w:tblCellMar>"
                + "</w:tblPr><w:tblGrid><w:gridCol w:w=\"\(half + gap / 2)\"/><w:gridCol w:w=\"\(half + gap / 2)\"/></w:tblGrid>"
                + "<w:tr><w:trPr><w:cantSplit/></w:trPr>"
            xml += cell(left, margin: "<w:right w:w=\"\(gap / 2)\" w:type=\"dxa\"/>")
            xml += cell(right, margin: "<w:left w:w=\"\(gap / 2)\" w:type=\"dxa\"/>")
            return xml + "</w:tr></w:tbl>"
        }

        private func runs(_ text: String, properties: String) -> String {
            var pieces = ""
            var current = ""
            func flush() {
                guard !current.isEmpty else { return }
                pieces += "<w:t xml:space=\"preserve\">\(LibraryDocx.escape(current))</w:t>"
                current = ""
            }
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 0x09:
                    flush()
                    pieces += "<w:tab/>"
                case 0x0A, 0x0D, 0x2028, 0x2029:
                    flush()
                    pieces += "<w:br/>"
                default:
                    current.unicodeScalars.append(scalar)
                }
            }
            flush()
            return pieces.isEmpty ? "" : "<w:r>\(properties)\(pieces)</w:r>"
        }

        // MARK: Styles

        /// 作品名用“标题”，集用“标题 1”，作者和 AI 说明用“正文”，元素用各自的样式。
        private mutating func styleID(for paragraph: Paragraph) -> String {
            switch paragraph.role {
            case .title: return "Title"
            case .episode: return "Heading1"
            case .byline, .aiStatement: return "Normal"
            case .element(_, let key, let name):
                if let found = elementStyles.first(where: { $0.key == key }) { return found.id }
                let id = "SMElement\(elementStyles.count + 1)"
                var unique = name
                var copy = 2
                while elementStyles.contains(where: { $0.name == unique }) || ["Title", "Normal"].contains(unique) {
                    unique = "\(name) \(copy)"
                    copy += 1
                }
                elementStyles.append((key, id, unique, paragraph))
                return id
            }
        }

        /// 写进样式的版式；“正文”没有，段落的版式直接写在段落上。
        private func baseParagraph(for paragraph: Paragraph, styleID: String) -> Paragraph? {
            switch paragraph.role {
            case .title: Self.titleBase(layout.format)
            case .episode: Self.episodeBase(layout.format)
            case .byline, .aiStatement: nil
            case .element: elementStyles.first { $0.id == styleID }?.base
            }
        }

        private static func titleBase(_ format: ScreenplaySubmissionFormat) -> Paragraph {
            Paragraph(text: "", role: .title, face: format.titleFace, size: format.titleSize.rawValue,
                      isBold: !format.titleFace.isDisplayFace, alignment: .center,
                      spacingAfter: CGFloat(format.bodySize.rawValue), keepsWithNext: true)
        }

        private static func episodeBase(_ format: ScreenplaySubmissionFormat) -> Paragraph {
            Paragraph(text: "", role: .episode, face: format.bodyFace, size: format.bodySize.rawValue,
                      isBold: true, alignment: .center, keepsWithNext: true)
        }

        private static func sameRun(_ a: Paragraph, _ b: Paragraph) -> Bool {
            guard a.face == b.face, a.size == b.size else { return false }
            return a.isBold == b.isBold && a.isItalic == b.isItalic
        }

        private static func sameSpacing(_ a: Paragraph, _ b: Paragraph) -> Bool {
            a.spacingBefore == b.spacingBefore && a.spacingAfter == b.spacingAfter
        }

        private static func sameIndent(_ a: Paragraph, _ b: Paragraph) -> Bool {
            a.leftIndent == b.leftIndent && a.rightIndent == b.rightIndent
        }

        private func runProperties(_ paragraph: Paragraph) -> String {
            var xml = "<w:rPr>" + Self.fonts(paragraph.face)
            if paragraph.isBold { xml += "<w:b/><w:bCs/>" }
            if paragraph.isItalic { xml += "<w:i/><w:iCs/>" }
            let size = Self.halfPoints(paragraph.size)
            return xml + "<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/></w:rPr>"
        }

        private func paragraphStyleXML(id: String, name: String, base: Paragraph, extra: String = "") -> String {
            var properties = ""
            if base.keepsWithNext { properties += "<w:keepNext/>" }
            properties += "<w:spacing w:before=\"\(Self.twips(base.spacingBefore))\" w:after=\"\(Self.twips(base.spacingAfter))\"/>"
            properties += "<w:ind w:left=\"\(Self.twips(base.leftIndent))\" w:right=\"\(Self.twips(base.rightIndent))\"/>"
            properties += "<w:jc w:val=\"\(Self.justification(base.alignment))\"/>" + extra
            var xml = "<w:style w:type=\"paragraph\"\(id.hasPrefix("SM") ? " w:customStyle=\"1\"" : "") w:styleId=\"\(id)\">"
            xml += "<w:name w:val=\"\(LibraryDocx.escape(name))\"/><w:basedOn w:val=\"Normal\"/><w:qFormat/>"
            return xml + "<w:pPr>\(properties)</w:pPr>" + runProperties(base) + "</w:style>"
        }

        private func stylesXML() -> String {
            let format = layout.format
            let size = Self.halfPoints(format.bodySize.rawValue)
            let line = Int((format.lineSpacing * 240).rounded())
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
            <w:docDefaults><w:rPrDefault><w:rPr>\(Self.fonts(format.bodyFace))\
            <w:sz w:val="\(size)"/><w:szCs w:val="\(size)"/><w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault>\
            <w:pPrDefault><w:pPr><w:widowControl/><w:spacing w:after="0" w:line="\(line)" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
            <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>
            """
            xml += paragraphStyleXML(id: "Title", name: "Title", base: Self.titleBase(format))
            xml += paragraphStyleXML(id: "Heading1", name: "heading 1", base: Self.episodeBase(format),
                                     extra: "<w:outlineLvl w:val=\"0\"/>")
            for style in elementStyles {
                xml += paragraphStyleXML(id: style.id, name: style.name, base: style.base)
            }
            xml += "<w:style w:type=\"paragraph\" w:styleId=\"Header\"><w:name w:val=\"header\"/><w:basedOn w:val=\"Normal\"/>"
                + "<w:pPr><w:jc w:val=\"right\"/></w:pPr></w:style>"
            xml += "<w:style w:type=\"table\" w:default=\"1\" w:styleId=\"TableNormal\"><w:name w:val=\"Normal Table\"/>"
                + "<w:tblPr><w:tblInd w:w=\"0\" w:type=\"dxa\"/><w:tblCellMar><w:top w:w=\"0\" w:type=\"dxa\"/>"
                + "<w:left w:w=\"108\" w:type=\"dxa\"/><w:bottom w:w=\"0\" w:type=\"dxa\"/>"
                + "<w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar></w:tblPr></w:style>"
            return xml + "</w:styles>"
        }

        // MARK: Parts

        private func sectionXML() -> String {
            let margins = "<w:pgMar w:top=\"\(Self.twips(layout.marginTop))\" w:right=\"\(Self.twips(layout.marginRight))\" "
                + "w:bottom=\"\(Self.twips(layout.marginBottom))\" w:left=\"\(Self.twips(layout.marginLeft))\" "
                + "w:header=\"\(Self.twips(layout.headerDistance))\" w:footer=\"\(Self.twips(layout.headerDistance))\" w:gutter=\"0\"/>"
            return "<w:sectPr><w:headerReference w:type=\"default\" r:id=\"rIdHeader\"/>"
                + "<w:pgSz w:w=\"\(Self.twips(layout.pageSize.width))\" w:h=\"\(Self.twips(layout.pageSize.height))\"/>"
                + margins + "<w:cols w:space=\"720\"/><w:titlePg/></w:sectPr>"
        }

        /// 右上角的页码。首页另设（`titlePg`）又没有首页页眉，所以第一页不印。
        private func headerXML() -> String {
            """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:p><w:pPr>\
            <w:pStyle w:val="Header"/></w:pPr><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r>\
            <w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
            <w:r><w:t>2</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p></w:hdr>
            """
        }

        /// 只写作品名；匿名时不写作者，不匿名才写。
        private func coreProperties() -> String {
            let stamp = ISO8601DateFormatter().string(from: Date())
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
            xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
            xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>\(LibraryDocx.escape(layout.title))</dc:title>
            """
            let author = layout.format.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if !layout.format.anonymous, !author.isEmpty {
                xml += "<dc:creator>\(LibraryDocx.escape(author))</dc:creator>"
            }
            return xml + "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created></cp:coreProperties>"
        }

        private static func documentXML(body: String) -> String {
            """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:body>\(body)</w:body></w:document>
            """
        }

        /// 不写兼容模式，Word 会以“兼容模式”打开。
        private static let settingsXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
        <w:defaultTabStop w:val="420"/><w:compat><w:compatSetting w:name="compatibilityMode" \
        w:uri="http://schemas.microsoft.com/office/word" w:val="15"/></w:compat></w:settings>
        """

        private static let contentTypes = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/word/document.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
        <Override PartName="/word/styles.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
        <Override PartName="/word/settings.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>\
        <Override PartName="/word/header1.xml" \
        ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>\
        <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>\
        </Types>
        """

        private static let packageRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
        Target="word/document.xml"/><Relationship Id="rId2" \
        Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" \
        Target="docProps/core.xml"/></Relationships>
        """

        private static let documentRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rIdStyles" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" \
        Target="styles.xml"/><Relationship Id="rIdSettings" \
        Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>\
        <Relationship Id="rIdHeader" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" \
        Target="header1.xml"/></Relationships>
        """

        // MARK: Helpers

        private static func fonts(_ face: ScreenplaySubmissionFormat.Face) -> String {
            let name = LibraryDocx.escape(face.rawValue)
            return "<w:rFonts w:hint=\"eastAsia\" w:ascii=\"\(name)\" w:hAnsi=\"\(name)\" w:eastAsia=\"\(name)\" w:cs=\"\(name)\"/>"
        }

        static func twips(_ points: CGFloat) -> Int { Int((points * 20).rounded()) }

        static func halfPoints(_ points: Double) -> Int { Int((points * 2).rounded()) }

        static func justification(_ alignment: NSTextAlignment) -> String {
            switch alignment {
            case .center: "center"
            case .right: "right"
            case .justified: "both"
            default: "left"
            }
        }
    }
}
