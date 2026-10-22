import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A Word document written from set text: Word's own heading styles (so
/// its navigation pane lists them), page breaks, columns, page numbers,
/// images and links. Cocoa's DOCX writer drops all but the text and its
/// look, so the parts are written here.
nonisolated enum LibraryDocx {
    struct Setup {
        var paper: LibraryPaper
        var style: LibraryExportStyle
        var title: String
        var author: String
    }

    static func data(_ text: NSAttributedString, setup: Setup) -> Data {
        var writer = Writer(text: text, setup: setup)
        return writer.archive()
    }

    private struct Media {
        let name: String
        let data: Data
    }

    private struct Writer {
        let text: NSAttributedString
        let string: NSString
        let setup: Setup
        let bodyCJK: String
        let headingCJK: String
        var relationships: [(id: String, type: String, target: String, external: Bool)] = []
        var media: [Media] = []
        var linkIDs: [String: String] = [:]
        var drawingID = 0

        init(text: NSAttributedString, setup: Setup) {
            self.text = text
            string = text.string as NSString
            self.setup = setup
            bodyCJK = setup.style.cjkFamily
            headingCJK = setup.style.headingCJKFamily
        }

        mutating func archive() -> Data {
            relationships.append(("rIdStyles", Self.relStyles, "styles.xml", false))
            var footerID: String?
            var headerID: String?
            switch setup.style.pageNumbers {
            case .none: break
            case .bottomCenter, .bottomRight:
                footerID = "rIdFooter"
                relationships.append(("rIdFooter", Self.relFooter, "footer1.xml", false))
            case .topRight:
                headerID = "rIdHeader"
                relationships.append(("rIdHeader", Self.relHeader, "header1.xml", false))
            }
            let body = paragraphs()
            let document = Self.documentXML(body: body + sectionXML(header: headerID, footer: footerID))

            var zip = LibraryZipWriter()
            zip.add("[Content_Types].xml", text: contentTypes(header: headerID != nil, footer: footerID != nil))
            zip.add("_rels/.rels", text: Self.packageRelationships)
            zip.add("docProps/core.xml", text: coreProperties())
            zip.add("word/document.xml", text: document)
            zip.add("word/styles.xml", text: stylesXML())
            zip.add("word/_rels/document.xml.rels", text: documentRelationships())
            if footerID != nil { zip.add("word/footer1.xml", text: pageNumberPart(tag: "ftr")) }
            if headerID != nil { zip.add("word/header1.xml", text: pageNumberPart(tag: "hdr")) }
            for item in media { zip.add("word/media/" + item.name, item.data, compressed: false) }
            return zip.finish()
        }

        // MARK: Paragraphs

        private mutating func paragraphs() -> String {
            var xml = ""
            var start = 0
            let length = string.length
            while start < length {
                var end = 0, contentsEnd = 0
                string.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd,
                                         for: NSRange(location: start, length: 0))
                xml += paragraph(NSRange(location: start, length: contentsEnd - start), lineEnd: contentsEnd,
                                 isLast: end >= length)
                start = max(end, start + 1)
            }
            if xml.isEmpty { xml = "<w:p/>" }
            return xml
        }

        private mutating func paragraph(_ range: NSRange, lineEnd: Int, isLast: Bool) -> String {
            var location = range.location
            var breaksPage = false
            while location < NSMaxRange(range), string.character(at: location) == 0x0C {
                breaksPage = true
                location += 1
            }
            let content = NSRange(location: location, length: NSMaxRange(range) - location)
            if breaksPage, content.length == 0, isLast { return "" }
            let probe = content.length > 0 ? content.location : min(lineEnd, max(text.length - 1, 0))
            let attributes = text.length > 0 ? text.attributes(at: probe, effectiveRange: nil) : [:]
            let level = attributes[LibraryRichText.headingLevelKey] as? Int
            let style = attributes[.paragraphStyle] as? NSParagraphStyle ?? .default

            var properties = ""
            if let level { properties += "<w:pStyle w:val=\"Heading\(min(max(level, 1), 6))\"/><w:keepNext/>" }
            if breaksPage { properties += "<w:pageBreakBefore/>" }
            if !style.tabStops.isEmpty {
                properties += "<w:tabs>" + style.tabStops.map {
                    "<w:tab w:val=\"left\" w:pos=\"\(Self.twips($0.location))\"/>"
                }.joined() + "</w:tabs>"
            }
            var spacing = "<w:spacing w:before=\"\(Self.twips(style.paragraphSpacingBefore))\" w:after=\"\(Self.twips(style.paragraphSpacing))\""
            if style.lineHeightMultiple > 0 {
                spacing += " w:line=\"\(Int((style.lineHeightMultiple * 240).rounded()))\" w:lineRule=\"auto\""
            }
            properties += spacing + "/>"
            let head = style.headIndent, first = style.firstLineHeadIndent
            var indent = "<w:ind w:left=\"\(Self.twips(head))\""
            if first > head { indent += " w:firstLine=\"\(Self.twips(first - head))\"" }
            if first < head { indent += " w:hanging=\"\(Self.twips(head - first))\"" }
            properties += indent + "/>"
            properties += "<w:jc w:val=\"\(Self.justification(style.alignment))\"/>"

            var runs = ""
            var openLink: String?
            if content.length > 0 {
                text.enumerateAttributes(in: content) { attributes, part, _ in
                    let link = LibraryDocx.address(attributes[.link])
                    if link != openLink {
                        if openLink != nil { runs += "</w:hyperlink>" }
                        if let link { runs += "<w:hyperlink r:id=\"\(linkID(link))\" w:history=\"1\">" }
                        openLink = link
                    }
                    runs += run(part, attributes: attributes)
                }
            }
            if openLink != nil { runs += "</w:hyperlink>" }
            return "<w:p><w:pPr>\(properties)</w:pPr>\(runs)</w:p>"
        }

        private mutating func run(_ range: NSRange, attributes: [NSAttributedString.Key: Any]) -> String {
            if let attachment = attributes[.attachment] as? NSTextAttachment {
                return image(attachment)
            }
            let raw = string.substring(with: range)
            guard !raw.isEmpty else { return "" }
            let properties = runProperties(attributes)
            var pieces = ""
            var current = ""
            func flush() {
                guard !current.isEmpty else { return }
                pieces += "<w:t xml:space=\"preserve\">\(LibraryDocx.escape(current))</w:t>"
                current = ""
            }
            for scalar in raw.unicodeScalars {
                switch scalar.value {
                case 0x09:
                    flush()
                    pieces += "<w:tab/>"
                case 0x2028:
                    flush()
                    pieces += "<w:br/>"
                case 0x0C, 0xFFFC:
                    continue
                case 0x00...0x08, 0x0B, 0x0E...0x1F, 0xFFFE, 0xFFFF:
                    continue
                default:
                    current.unicodeScalars.append(scalar)
                }
            }
            flush()
            guard !pieces.isEmpty else { return "" }
            return "<w:r>\(properties)\(pieces)</w:r>"
        }

        private func runProperties(_ attributes: [NSAttributedString.Key: Any]) -> String {
            let font = attributes[.font] as? NSFont ?? setup.style.textFont()
            let traits = font.fontDescriptor.symbolicTraits
            let family = LibraryDocx.family(of: font)
            let eastAsia = attributes[LibraryRichText.headingLevelKey] == nil ? bodyCJK : headingCJK
            var xml = "<w:rPr><w:rFonts w:ascii=\"\(LibraryDocx.escape(family))\" w:hAnsi=\"\(LibraryDocx.escape(family))\" "
                + "w:eastAsia=\"\(LibraryDocx.escape(eastAsia))\" w:cs=\"\(LibraryDocx.escape(family))\"/>"
            if traits.contains(.bold) { xml += "<w:b/><w:bCs/>" }
            let oblique = ((attributes[.obliqueness] as? NSNumber)?.doubleValue ?? 0) != 0
            if traits.contains(.italic) || oblique { xml += "<w:i/><w:iCs/>" }
            if let strike = attributes[.strikethroughStyle] as? Int, strike != 0 { xml += "<w:strike/>" }
            if let color = attributes[.foregroundColor] as? NSColor {
                let hex = LibraryExportFonts.hex(color)
                if hex != "000000" { xml += "<w:color w:val=\"\(hex)\"/>" }
            }
            let size = Int((font.pointSize * 2).rounded())
            xml += "<w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/>"
            if let background = attributes[.backgroundColor] as? NSColor {
                xml += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(LibraryExportFonts.hex(background))\"/>"
            }
            if let offset = (attributes[.baselineOffset] as? NSNumber)?.doubleValue, offset > 0 {
                xml += "<w:vertAlign w:val=\"superscript\"/>"
            }
            return xml + "</w:rPr>"
        }

        private mutating func linkID(_ address: String) -> String {
            if let id = linkIDs[address] { return id }
            let id = "rIdLink\(linkIDs.count + 1)"
            linkIDs[address] = id
            relationships.append((id, Self.relLink, address, true))
            return id
        }

        // MARK: Images

        private mutating func image(_ attachment: NSTextAttachment) -> String {
            guard let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents,
                  let (bytes, fileExtension) = LibraryDocx.wordImage(data) else { return "" }
            let size = attachment.bounds.size
            guard size.width > 0, size.height > 0 else { return "" }
            drawingID += 1
            let name = "image\(drawingID).\(fileExtension)"
            media.append(Media(name: name, data: bytes))
            let id = "rIdImage\(drawingID)"
            relationships.append((id, Self.relImage, "media/" + name, false))
            let cx = Int((size.width * 12_700).rounded()), cy = Int((size.height * 12_700).rounded())
            return """
            <w:r><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="\(cx)" cy="\(cy)"/>\
            <wp:docPr id="\(drawingID)" name="图片 \(drawingID)"/><a:graphic>\
            <a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic>\
            <pic:nvPicPr><pic:cNvPr id="\(drawingID)" name="\(name)"/><pic:cNvPicPr/></pic:nvPicPr>\
            <pic:blipFill><a:blip r:embed="\(id)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm>\
            <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic>\
            </wp:inline></w:drawing></w:r>
            """
        }

        // MARK: Parts

        private func sectionXML(header: String?, footer: String?) -> String {
            let paper = setup.paper, style = setup.style
            var xml = "<w:sectPr>"
            if let header { xml += "<w:headerReference w:type=\"default\" r:id=\"\(header)\"/>" }
            if let footer { xml += "<w:footerReference w:type=\"default\" r:id=\"\(footer)\"/>" }
            xml += "<w:pgSz w:w=\"\(Self.twips(paper.width))\" w:h=\"\(Self.twips(paper.height))\"/>"
            xml += "<w:pgMar w:top=\"\(Self.twips(style.marginTop))\" w:right=\"\(Self.twips(style.marginRight))\" "
                + "w:bottom=\"\(Self.twips(style.marginBottom))\" w:left=\"\(Self.twips(style.marginLeft))\" "
                + "w:header=\"\(Self.twips(style.marginTop / 2))\" w:footer=\"\(Self.twips(style.marginBottom / 2))\" w:gutter=\"0\"/>"
            if style.columns > 1 {
                xml += "<w:cols w:num=\"\(min(style.columns, 3))\" w:space=\"\(Self.twips(style.columnGap))\"/>"
            } else {
                xml += "<w:cols w:space=\"720\"/>"
            }
            return xml + "</w:sectPr>"
        }

        private func stylesXML() -> String {
            let style = setup.style
            let family = LibraryDocx.escape(LibraryDocx.family(of: style.textFont()))
            let headingFamily = LibraryDocx.escape(LibraryDocx.family(of: style.headingFont()))
            let size = Int((style.fontSize * 2).rounded())
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\
            <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="\(family)" w:hAnsi="\(family)" \
            w:eastAsia="\(LibraryDocx.escape(bodyCJK))" w:cs="\(family)"/><w:sz w:val="\(size)"/><w:szCs w:val="\(size)"/>\
            <w:lang w:val="en-US" w:eastAsia="zh-CN"/></w:rPr></w:rPrDefault><w:pPrDefault/></w:docDefaults>\
            <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>
            """
            let headingEastAsia = LibraryDocx.escape(headingCJK)
            let bold = style.boldHeadings ? "<w:b/><w:bCs/>" : ""
            for level in 1...6 {
                let scale = Double(style.headingScales[level - 1])
                let headingSize = Int((style.fontSize * scale * 2).rounded())
                let fonts = "<w:rFonts w:ascii=\"\(headingFamily)\" w:hAnsi=\"\(headingFamily)\" "
                    + "w:eastAsia=\"\(headingEastAsia)\" w:cs=\"\(headingFamily)\"/>"
                let size = "<w:sz w:val=\"\(headingSize)\"/><w:szCs w:val=\"\(headingSize)\"/>"
                xml += "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/>"
                xml += "<w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:uiPriority w:val=\"9\"/><w:qFormat/>"
                xml += "<w:pPr><w:keepNext/><w:keepLines/><w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr>"
                xml += "<w:rPr>"
                xml += fonts
                xml += bold
                xml += size
                xml += "</w:rPr></w:style>"
            }
            return xml + "</w:styles>"
        }

        private func pageNumberPart(tag: String) -> String {
            let style = setup.style
            let alignment = style.pageNumbers == .bottomCenter ? "center" : "right"
            let font = LibraryDocx.escape(LibraryDocx.family(of: style.textFont()))
            let size = Int((max(8, style.fontSize * 0.85) * 2).rounded())
            return """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:\(tag) xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><w:p><w:pPr>\
            <w:jc w:val="\(alignment)"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="\(font)" w:hAnsi="\(font)"/>\
            <w:sz w:val="\(size)"/></w:rPr><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:rPr>\
            <w:sz w:val="\(size)"/></w:rPr><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r><w:r>\
            <w:fldChar w:fldCharType="separate"/></w:r><w:r><w:rPr><w:sz w:val="\(size)"/></w:rPr><w:t>1</w:t></w:r>\
            <w:r><w:fldChar w:fldCharType="end"/></w:r></w:p></w:\(tag)>
            """
        }

        private func contentTypes(header: Bool, footer: Bool) -> String {
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
            <Default Extension="xml" ContentType="application/xml"/>\
            <Default Extension="png" ContentType="image/png"/>\
            <Default Extension="jpeg" ContentType="image/jpeg"/>\
            <Default Extension="gif" ContentType="image/gif"/>\
            <Override PartName="/word/document.xml" \
            ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
            <Override PartName="/word/styles.xml" \
            ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
            <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
            """
            if footer {
                xml += "<Override PartName=\"/word/footer1.xml\" "
                    + "ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml\"/>"
            }
            if header {
                xml += "<Override PartName=\"/word/header1.xml\" "
                    + "ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml\"/>"
            }
            return xml + "</Types>"
        }

        private func documentRelationships() -> String {
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
            """
            for item in relationships {
                xml += "<Relationship Id=\"\(item.id)\" Type=\"\(item.type)\" Target=\"\(LibraryDocx.escape(item.target))\""
                    + (item.external ? " TargetMode=\"External\"" : "") + "/>"
            }
            return xml + "</Relationships>"
        }

        private func coreProperties() -> String {
            let stamp = ISO8601DateFormatter().string(from: Date())
            var xml = """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
            xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
            xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><dc:title>\(LibraryDocx.escape(setup.title))</dc:title>
            """
            if !setup.author.isEmpty { xml += "<dc:creator>\(LibraryDocx.escape(setup.author))</dc:creator>" }
            return xml + "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created></cp:coreProperties>"
        }

        private static func documentXML(body: String) -> String {
            """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
            xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
            xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
            xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
            xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)</w:body></w:document>
            """
        }

        private static let packageRelationships = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" \
        Target="word/document.xml"/><Relationship Id="rId2" \
        Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" \
        Target="docProps/core.xml"/></Relationships>
        """

        private static let relStyles = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"
        private static let relFooter = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer"
        private static let relHeader = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/header"
        private static let relImage = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image"
        private static let relLink = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink"

        static func twips(_ points: CGFloat) -> Int { Int((points * 20).rounded()) }
        static func twips(_ points: Double) -> Int { Int((points * 20).rounded()) }

        static func justification(_ alignment: NSTextAlignment) -> String {
            switch alignment {
            case .center: "center"
            case .right: "right"
            case .justified: "both"
            default: "left"
            }
        }
    }

    // MARK: Helpers

    /// Word's name for a face's family; the system font's hidden names
    /// become faces Word knows.
    static func family(of font: NSFont) -> String {
        let family = font.familyName ?? font.fontName
        guard family.hasPrefix(".") else { return family }
        return font.fontDescriptor.symbolicTraits.contains(.monoSpace) ? "Menlo" : "Helvetica Neue"
    }

    static func address(_ value: Any?) -> String? {
        let candidate: String?
        if let url = value as? URL { candidate = url.absoluteString } else { candidate = value as? String }
        guard let candidate, let scheme = URL(string: candidate)?.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme) else { return nil }
        return candidate
    }

    /// PNG, JPEG or GIF as they are; anything else turned into PNG.
    static func wordImage(_ data: Data) -> (Data, String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return nil }
        if type == UTType.png.identifier { return (data, "png") }
        if type == UTType.jpeg.identifier { return (data, "jpeg") }
        if type == UTType.gif.identifier { return (data, "gif") }
        guard let image = LibraryPDF.picture(data, longestSide: 1_200) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString,
                                                                 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (output as Data, "png")
    }

    /// XML 转义。XML 不允许的字符（NUL、垂直制表符等从别的程序粘贴进来、编辑器里看不见的
    /// 控制字符，以及 U+FFFE/U+FFFF）直接去掉：留着一个就会让整份 Word 或 ePub 打不开。
    /// 正文本身不改。
    static func escape(_ string: String) -> String {
        var result = ""
        result.reserveCapacity(string.utf8.count)
        for character in string.unicodeScalars {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default:
                guard isXMLCharacter(character) else { continue }
                result.unicodeScalars.append(character)
            }
        }
        return result
    }

    /// XML 1.0 的 Char：#x9 | #xA | #xD | [#x20-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF]。
    static func isXMLCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: true
        default: false
        }
    }
}
