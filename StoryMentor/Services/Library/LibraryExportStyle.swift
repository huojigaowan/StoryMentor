import AppKit
import CoreText
import Foundation
import Observation

/// What lies between two sheets in set text and exports.
nonisolated enum LibrarySheetBreak: String, Codable, CaseIterable, Identifiable, Sendable {
    case space, divider, page

    var id: String { rawValue }

    var title: String {
        switch self {
        case .space: "空行"
        case .divider: "分隔符"
        case .page: "新的一页"
        }
    }
}

/// An export style, as Ulysses' 样式 sets one: the type, the spacing and the
/// page of a PDF, a Word document, a web page or a book. Built-in styles are
/// locked; 添加样式… makes a copy the author can change.
nonisolated struct LibraryExportStyle: Codable, Hashable, Identifiable, Sendable {
    /// The sections of the style library, each for its own formats.
    nonisolated enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case pages, html, epub

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pages: "PDF/DOCX"
            case .html: "HTML"
            case .epub: "ePub"
            }
        }
    }

    nonisolated enum PageNumbers: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, bottomCenter, bottomRight, topRight

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: "无"
            case .bottomCenter: "页脚居中"
            case .bottomRight: "页脚右侧"
            case .topRight: "页眉右侧"
            }
        }
    }

    /// What sets a book's title apart (ePub).
    nonisolated enum TitleFlourish: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, ornament, rule

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: "无"
            case .ornament: "花饰"
            case .rule: "横线"
            }
        }
    }

    var id: String
    var name: String
    var kind: Kind

    // 正文
    /// A PostScript name; empty is the system font.
    var fontName = ""
    /// The face for Chinese and Japanese; empty matches the text font
    /// (宋体 beside a serif, 苹方 beside a sans serif).
    var cjkFontName = ""
    /// Points on a page, CSS pixels on a web page; a book's reader picks its own.
    var fontSize = 11.0
    var lineHeight = 1.5
    /// Room after a paragraph, in lines of the text size.
    var paragraphSpacing = 0.6
    /// The first line of a paragraph, in characters.
    var firstLineIndent = 0.0
    var justified = false

    // 标题
    /// Empty sets headings in the text font.
    var headingFontName = ""
    /// 一级标题 against the text; the levels below step down to the text size.
    var headingScale = 1.8
    var boldHeadings = true
    var centeredHeadings = false
    /// 一级标题 in capitals (Latin letters).
    var uppercaseTitles = false
    /// 一级标题 and a book's title, as RRGGBB.
    var titleColor = "000000"
    var linkColor = "0B5CAD"
    var titleFlourish: TitleFlourish = .none

    // 页面
    var marginTop = 72.0
    var marginBottom = 72.0
    var marginLeft = 72.0
    var marginRight = 72.0
    var columns = 1
    var columnGap = 18.0
    var pageNumbers: PageNumbers = .bottomRight

    // 文稿
    var sheetBreak: LibrarySheetBreak = .space
    /// 一级标题 begins a new page (PDF, DOCX) or a new file (ePub).
    var headingsStartPage = false

    init(id: String, name: String, kind: Kind) {
        self.id = id
        self.name = name
        self.kind = kind
    }

    var isBuiltIn: Bool { Self.builtIn.contains { $0.id == id } }

    /// A copy the author can change.
    func copy(named title: String) -> LibraryExportStyle {
        var copy = self
        copy.id = "custom-" + UUID().uuidString
        copy.name = title
        return copy
    }

    // MARK: Reading older and newer styles

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, fontName, cjkFontName, fontSize, lineHeight, paragraphSpacing, firstLineIndent, justified
        case headingFontName, headingScale, boldHeadings, centeredHeadings, uppercaseTitles, titleColor, linkColor
        case titleFlourish, marginTop, marginBottom, marginLeft, marginRight, columns, columnGap, pageNumbers
        case sheetBreak, headingsStartPage
    }

    /// A stored style keeps what it has; anything it lacks takes the default.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(String.self, forKey: .id),
                  name: try values.decode(String.self, forKey: .name),
                  kind: try values.decode(Kind.self, forKey: .kind))
        func take<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) {
            if let stored = try? values.decodeIfPresent(Value.self, forKey: key) { value = stored }
        }
        take(.fontName, &fontName)
        take(.cjkFontName, &cjkFontName)
        take(.fontSize, &fontSize)
        take(.lineHeight, &lineHeight)
        take(.paragraphSpacing, &paragraphSpacing)
        take(.firstLineIndent, &firstLineIndent)
        take(.justified, &justified)
        take(.headingFontName, &headingFontName)
        take(.headingScale, &headingScale)
        take(.boldHeadings, &boldHeadings)
        take(.centeredHeadings, &centeredHeadings)
        take(.uppercaseTitles, &uppercaseTitles)
        take(.titleColor, &titleColor)
        take(.linkColor, &linkColor)
        take(.titleFlourish, &titleFlourish)
        take(.marginTop, &marginTop)
        take(.marginBottom, &marginBottom)
        take(.marginLeft, &marginLeft)
        take(.marginRight, &marginRight)
        take(.columns, &columns)
        take(.columnGap, &columnGap)
        take(.pageNumbers, &pageNumbers)
        take(.sheetBreak, &sheetBreak)
        take(.headingsStartPage, &headingsStartPage)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(kind, forKey: .kind)
        try values.encode(fontName, forKey: .fontName)
        try values.encode(cjkFontName, forKey: .cjkFontName)
        try values.encode(fontSize, forKey: .fontSize)
        try values.encode(lineHeight, forKey: .lineHeight)
        try values.encode(paragraphSpacing, forKey: .paragraphSpacing)
        try values.encode(firstLineIndent, forKey: .firstLineIndent)
        try values.encode(justified, forKey: .justified)
        try values.encode(headingFontName, forKey: .headingFontName)
        try values.encode(headingScale, forKey: .headingScale)
        try values.encode(boldHeadings, forKey: .boldHeadings)
        try values.encode(centeredHeadings, forKey: .centeredHeadings)
        try values.encode(uppercaseTitles, forKey: .uppercaseTitles)
        try values.encode(titleColor, forKey: .titleColor)
        try values.encode(linkColor, forKey: .linkColor)
        try values.encode(titleFlourish, forKey: .titleFlourish)
        try values.encode(marginTop, forKey: .marginTop)
        try values.encode(marginBottom, forKey: .marginBottom)
        try values.encode(marginLeft, forKey: .marginLeft)
        try values.encode(marginRight, forKey: .marginRight)
        try values.encode(columns, forKey: .columns)
        try values.encode(columnGap, forKey: .columnGap)
        try values.encode(pageNumbers, forKey: .pageNumbers)
        try values.encode(sheetBreak, forKey: .sheetBreak)
        try values.encode(headingsStartPage, forKey: .headingsStartPage)
    }
}

// MARK: - Built-in styles

nonisolated extension LibraryExportStyle {
    private static func make(_ id: String, _ name: String, _ kind: Kind,
                             _ configure: (inout LibraryExportStyle) -> Void) -> LibraryExportStyle {
        var style = LibraryExportStyle(id: id, name: name, kind: kind)
        configure(&style)
        return style
    }

    static let academica = make("academica", "Academica", .pages) {
        $0.fontName = "Charter-Roman"
        $0.lineHeight = 1.55
        $0.paragraphSpacing = 0.5
        $0.justified = true
        $0.headingScale = 1.7
        $0.pageNumbers = .bottomCenter
    }

    static let business = make("business", "Business", .pages) {
        $0.fontName = "Georgia"
        $0.fontSize = 10.5
        $0.lineHeight = 1.45
        $0.paragraphSpacing = 0.7
        $0.headingFontName = "HelveticaNeue-Bold"
        $0.headingScale = 2.4
        $0.marginLeft = 64
        $0.marginRight = 64
    }

    static let columns = make("columns", "Columns", .pages) {
        $0.fontName = "Times-Roman"
        $0.fontSize = 9.5
        $0.lineHeight = 1.3
        $0.paragraphSpacing = 0.4
        $0.justified = true
        $0.headingFontName = "HelveticaNeue-Bold"
        $0.headingScale = 1.7
        $0.columns = 2
        $0.marginTop = 54
        $0.marginBottom = 54
        $0.marginLeft = 54
        $0.marginRight = 54
        $0.pageNumbers = .bottomCenter
    }

    static let manuscript = make("manuscript", "Manuscript", .pages) {
        $0.fontName = "Courier"
        $0.fontSize = 12
        $0.lineHeight = 2
        $0.paragraphSpacing = 0
        $0.firstLineIndent = 2
        $0.headingScale = 1
        $0.centeredHeadings = true
        $0.pageNumbers = .topRight
        $0.sheetBreak = .page
    }

    static let papers = make("papers", "Papers", .pages) {
        $0.fontName = "Palatino-Roman"
        $0.lineHeight = 1.5
        $0.paragraphSpacing = 0
        $0.firstLineIndent = 2
        $0.justified = true
        $0.headingScale = 1.15
        $0.centeredHeadings = true
        $0.pageNumbers = .bottomCenter
    }

    static let revision = make("revision", "Revision", .pages) {
        $0.fontName = "Charter-Roman"
        $0.lineHeight = 2
        $0.paragraphSpacing = 0.3
        $0.headingFontName = "AvenirNext-Bold"
        $0.headingScale = 1.8
        $0.marginRight = 162
    }

    static let swissKnife = make("swiss-knife", "Swiss Knife", .pages) {
        $0.fontName = "HelveticaNeue"
        $0.lineHeight = 1.45
        $0.headingFontName = "HelveticaNeue-Bold"
        $0.headingScale = 1.9
    }

    static let georgia = make("html-georgia", "Georgia", .html) {
        $0.fontName = "Georgia"
        $0.fontSize = 19
        $0.lineHeight = 1.65
        $0.paragraphSpacing = 1
        $0.headingScale = 1.75
    }

    static let helveticaNeue = make("html-helvetica-neue", "Helvetica Neue", .html) {
        $0.fontName = "HelveticaNeue"
        $0.fontSize = 17
        $0.lineHeight = 1.6
        $0.paragraphSpacing = 0.9
        $0.headingFontName = "HelveticaNeue-Bold"
        $0.headingScale = 1.9
    }

    static let epubDefault = make("epub-default", "Default", .epub) {
        $0.fontName = "Georgia"
        $0.lineHeight = 1.6
        $0.paragraphSpacing = 0.8
        $0.headingScale = 1.9
        $0.centeredHeadings = true
        $0.uppercaseTitles = true
        $0.titleColor = "8B1A1A"
        $0.titleFlourish = .ornament
    }

    static let meetCharter = make("epub-meet-charter", "Meet Charter", .epub) {
        $0.fontName = "Charter-Roman"
        $0.lineHeight = 1.55
        $0.headingScale = 1.9
        $0.titleFlourish = .rule
    }

    static let simple = make("epub-simple", "Simple", .epub) {
        $0.fontName = "Georgia"
        $0.lineHeight = 1.6
        $0.paragraphSpacing = 0
        $0.firstLineIndent = 2
        $0.boldHeadings = false
        $0.headingScale = 1.8
    }

    static let builtIn: [LibraryExportStyle] = [
        academica, business, columns, manuscript, papers, revision, swissKnife,
        georgia, helveticaNeue,
        epubDefault, meetCharter, simple,
    ]

    static func defaultStyle(for kind: Kind) -> LibraryExportStyle {
        switch kind {
        case .pages: swissKnife
        case .html: georgia
        case .epub: epubDefault
        }
    }
}

// MARK: - Type

nonisolated extension LibraryExportStyle {
    /// The text face at `size`, with Chinese and Japanese from the style's
    /// companion face.
    func textFont(size: CGFloat? = nil) -> NSFont {
        LibraryExportFonts.font(fontName, size: size ?? CGFloat(fontSize))
    }

    /// The face headings are set in, before their size and weight.
    func headingFont(size: CGFloat? = nil) -> NSFont {
        LibraryExportFonts.font(headingFontName.isEmpty ? fontName : headingFontName, size: size ?? CGFloat(fontSize))
    }

    /// The family Chinese and Japanese are set in.
    var cjkFamily: String {
        if !cjkFontName.isEmpty, let font = NSFont(name: cjkFontName, size: 12), let family = font.familyName {
            return family
        }
        return LibraryExportFonts.companionFamily(for: textFont(size: 12))
    }

    var headingCJKFamily: String {
        if !cjkFontName.isEmpty { return cjkFamily }
        return LibraryExportFonts.companionFamily(for: headingFont(size: 12))
    }

    /// Heading sizes against the text, from 一级标题 down.
    var headingScales: [CGFloat] {
        let top = CGFloat(max(headingScale, 1))
        return [top, 1 + (top - 1) * 0.62, 1 + (top - 1) * 0.36, 1 + (top - 1) * 0.18, 1, 1]
    }

    var titleNSColor: NSColor { LibraryExportFonts.color(hex: titleColor) ?? .black }
    var linkNSColor: NSColor { LibraryExportFonts.color(hex: linkColor) ?? .linkColor }

    /// The set text of a page or a thumbnail: black on white, never the
    /// editor's theme.
    func richTextStyle(textWidth: CGFloat, maxImageHeight: CGFloat) -> LibraryRichText.Style {
        let size = CGFloat(fontSize)
        var style = LibraryRichText.Style(font: textFont())
        style.headingFont = headingFont()
        style.headingScales = headingScales
        style.boldHeadings = boldHeadings
        style.text = .black
        style.heading = .black
        style.titleColor = titleNSColor
        style.uppercaseTitles = uppercaseTitles
        style.link = linkNSColor
        style.codeBackground = NSColor(white: 0.95, alpha: 1)
        style.lineHeight = CGFloat(lineHeight)
        style.paragraphSpacing = CGFloat(paragraphSpacing) * size
        style.firstLineIndent = CGFloat(firstLineIndent) * size
        style.alignment = justified ? .justified : .natural
        style.headingAlignment = centeredHeadings ? .center : .natural
        style.textWidth = textWidth
        style.maxImageHeight = maxImageHeight
        style.sheetBreak = sheetBreak
        style.headingsStartPage = headingsStartPage
        style.marksHeadings = true
        return style
    }
}

/// Faces for exports, safe to use away from the main thread.
nonisolated enum LibraryExportFonts {
    static func font(_ name: String, size: CGFloat) -> NSFont {
        if !name.isEmpty, let font = NSFont(name: name, size: size) { return font }
        return .systemFont(ofSize: size)
    }

    /// 宋体 beside a serif, 苹方 beside a sans serif, 楷体 beside a script.
    static func companionFamily(for font: NSFont) -> String {
        let traits = CTFontGetSymbolicTraits(font as CTFont)
        let style = CTFontStylisticClass(rawValue: traits.rawValue & CTFontSymbolicTraits.traitClassMask.rawValue)
        switch style {
        case .oldStyleSerifsClass, .transitionalSerifsClass, .modernSerifsClass, .clarendonSerifsClass,
             .slabSerifsClass, .freeformSerifsClass:
            return "Songti SC"
        case .scriptsClass:
            return "Kaiti SC"
        default:
            return "PingFang SC"
        }
    }

    /// `font` with Chinese and Japanese set in `family`, of the same weight.
    static func withCompanion(_ font: NSFont, family: String) -> NSFont {
        var companion = NSFontDescriptor(fontAttributes: [.family: family])
        let traits = font.fontDescriptor.symbolicTraits.intersection([.bold])
        if !traits.isEmpty { companion = companion.withSymbolicTraits(traits) }
        let descriptor = font.fontDescriptor.addingAttributes([.cascadeList: [companion]])
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    /// Sets the companion face under every face in `text`: the heading
    /// family under headings, the text family everywhere else.
    static func applyCompanions(to text: NSMutableAttributedString, body: String, heading: String) {
        var made: [String: NSFont] = [:]
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            guard let font = attributes[.font] as? NSFont else { return }
            let family = attributes[LibraryRichText.headingLevelKey] == nil ? body : heading
            let key = "\(font.fontName)|\(font.pointSize)|\(family)"
            let replacement = made[key] ?? withCompanion(font, family: family)
            made[key] = replacement
            text.addAttribute(.font, value: replacement, range: range)
        }
    }

    static func color(hex: String) -> NSColor? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// RRGGBB of a colour, as Word and CSS write it.
    static func hex(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "000000" }
        func part(_ value: CGFloat) -> String {
            String(format: "%02X", Int((min(max(value, 0), 1) * 255).rounded()))
        }
        return part(rgb.redComponent) + part(rgb.greenComponent) + part(rgb.blueComponent)
    }
}

// MARK: - Paper

/// A paper size, named as macOS names it in 纸张尺寸.
nonisolated struct LibraryPaper: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    /// Points.
    var width: Double
    var height: Double

    var size: CGSize { CGSize(width: width, height: height) }

    static let a4 = LibraryPaper(id: "a4", name: "A4", width: 595.28, height: 841.89)
    static let letter = LibraryPaper(id: "letter", name: "美国信纸", width: 612, height: 792)

    /// The list macOS offers without a printer, in its order.
    static let standard: [LibraryPaper] = [
        LibraryPaper(id: "envelope-10", name: "10号信封", width: 297, height: 684),
        LibraryPaper(id: "a3", name: "A3", width: 841.89, height: 1_190.55),
        a4,
        LibraryPaper(id: "a5", name: "A5", width: 419.53, height: 595.28),
        LibraryPaper(id: "b5", name: "B5", width: 498.9, height: 708.66),
        LibraryPaper(id: "envelope-dl", name: "DL信封", width: 311.81, height: 623.62),
        LibraryPaper(id: "envelope-choukei-3", name: "Envelope Choukei 3", width: 340.16, height: 666.14),
        LibraryPaper(id: "jis-b5", name: "JIS B5", width: 515.91, height: 728.5),
        LibraryPaper(id: "roc-16k", name: "ROC 16K", width: 558.43, height: 773.86),
        LibraryPaper(id: "tabloid", name: "小报用纸", width: 792, height: 1_224),
        LibraryPaper(id: "tabloid-extra", name: "小报用纸（特大）", width: 864, height: 1_296),
        letter,
        LibraryPaper(id: "legal", name: "美国法定用纸", width: 612, height: 1_008),
        LibraryPaper(id: "super-b", name: "超大B/A3型", width: 936, height: 1_368),
    ]

    static let customID = "custom"

    /// 自定义…: a size from the page setup panel.
    static func custom(width: Double, height: Double) -> LibraryPaper {
        let millimetres = { (points: Double) in Int((points / 72 * 25.4).rounded()) }
        return LibraryPaper(id: customID, name: "自定义（\(millimetres(width)) × \(millimetres(height)) 毫米）",
                            width: width, height: height)
    }
}

// MARK: - The library

/// The built-in styles and the author's copies, kept per Mac like the
/// themes and the markups.
@MainActor
@Observable
final class LibraryExportStyleStore {
    static let shared = LibraryExportStyleStore()
    static let customKey = "storymentor.library.exportStyles"

    private(set) var custom: [LibraryExportStyle] = []

    private init() {
        reload()
    }

    var all: [LibraryExportStyle] { LibraryExportStyle.builtIn + custom }

    func styles(_ kind: LibraryExportStyle.Kind) -> [LibraryExportStyle] {
        all.filter { $0.kind == kind }
    }

    /// The style with `id`, or the section's own when it is gone.
    func style(_ id: String, kind: LibraryExportStyle.Kind) -> LibraryExportStyle {
        all.first { $0.id == id && $0.kind == kind } ?? .defaultStyle(for: kind)
    }

    func reload() {
        if let data = EditorPreferences.defaults.data(forKey: Self.customKey),
           let styles = try? JSONDecoder().decode([LibraryExportStyle].self, from: data) {
            custom = styles.filter { !$0.isBuiltIn }
        } else {
            custom = []
        }
    }

    /// 添加样式… and 复制: a copy named after the original.
    @discardableResult
    func addCopy(of style: LibraryExportStyle) -> LibraryExportStyle {
        let base = style.name + " 副本"
        var title = base
        var number = 2
        while all.contains(where: { $0.name == title && $0.kind == style.kind }) {
            title = "\(base) \(number)"
            number += 1
        }
        let copy = style.copy(named: title)
        custom.append(copy)
        persist()
        return copy
    }

    func update(_ style: LibraryExportStyle) {
        guard !style.isBuiltIn, let index = custom.firstIndex(where: { $0.id == style.id }),
              custom[index] != style else { return }
        custom[index] = style
        persist()
    }

    func delete(_ id: String) {
        custom.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        let defaults = EditorPreferences.defaults
        if custom.isEmpty {
            defaults.removeObject(forKey: Self.customKey)
        } else if let data = try? JSONEncoder().encode(custom) {
            defaults.set(data, forKey: Self.customKey)
        }
    }
}
