import AppKit
import Foundation

/// 征稿写明的剧本版式：字体、字号、行距，作者信息与 AI 使用说明。Word 版和同样
/// 版式的 PDF 都按它排；元素的缩进、对齐、段距和粗细仍是打印版的（Final Draft 版式），
/// 纸张 A4。
nonisolated struct ScreenplaySubmissionFormat: Codable, Equatable, Sendable {
    /// 征稿启事里写的字体。名字原样写进 Word，评审的电脑上就用这些字体；这台 Mac
    /// 排 PDF 时用系统里对应的字体。
    enum Face: String, Codable, CaseIterable, Identifiable, Sendable {
        case song = "宋体"
        case fangSong = "仿宋"
        case kai = "楷体"
        case hei = "黑体"
        case xiaoBiaoSong = "方正小标宋简体"

        var id: String { rawValue }

        var title: String { self == .xiaoBiaoSong ? "方正小标宋" : rawValue }

        /// 排 PDF 用的字体，先到先用。方正小标宋只有装了才有，没装时用宋体的粗体。
        var macFontNames: [String] {
            switch self {
            case .song: ["STSongti-SC-Regular", "STSong"]
            case .fangSong: ["STFangsong"]
            case .kai: ["STKaitiSC-Regular", "STKaiti"]
            case .hei: ["STHeitiSC-Medium", "STHeiti"]
            case .xiaoBiaoSong: ["FZXiaoBiaoSong-B05S", "FZXBSJW--GB1-0", "STSongti-SC-Bold"]
            }
        }

        /// 标题用方正小标宋时本身就粗，不再加粗。
        var isDisplayFace: Bool { self == .xiaoBiaoSong }
    }

    /// 中文字号，单位磅。
    enum Size: Double, Codable, CaseIterable, Identifiable, Sendable {
        case wuHao = 10.5
        case xiaoSi = 12
        case siHao = 14
        case xiaoSan = 15
        case sanHao = 16
        case erHao = 22

        var id: Double { rawValue }

        var title: String {
            switch self {
            case .wuHao: "五号"
            case .xiaoSi: "小四"
            case .siHao: "四号"
            case .xiaoSan: "小三"
            case .sanHao: "三号"
            case .erHao: "二号"
            }
        }
    }

    enum AINote: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, notUsed, used

        var id: String { rawValue }

        var title: String {
            switch self {
            case .none: "不写"
            case .notUsed: "写明未使用 AI"
            case .used: "说明 AI 的使用"
            }
        }
    }

    static let notUsedStatement = "本剧本未使用人工智能（AI）生成技术。"

    var bodyFace = Face.song
    var bodySize = Size.xiaoSi
    var titleFace = Face.song
    var titleSize = Size.xiaoSan
    /// 行距，倍数。
    var lineSpacing = 1.5
    /// 匿名评审：正文和文件属性里都不写作者姓名、单位。
    var anonymous = true
    /// 不匿名时写在作品名下面。
    var author = ""
    var aiNote = AINote.none
    var aiDetail = ""

    /// 作品名下面的 AI 使用说明，没有时为 nil。
    var aiStatement: String? {
        switch aiNote {
        case .none: nil
        case .notUsed: Self.notUsedStatement
        case .used:
            aiDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : aiDetail.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// 征稿启事里写明的版式，只管字体、字号和行距（青岛还要求匿名）。
    struct Preset: Identifiable, Sendable {
        let id: String
        let title: String
        let detail: String
        let apply: @Sendable (inout ScreenplaySubmissionFormat) -> Void
    }

    static let presets: [Preset] = [
        Preset(id: "general", title: "通用", detail: "没写明版式时最稳妥：宋体小四，1.5 倍行距，A4。") {
            $0.bodyFace = .song; $0.bodySize = .xiaoSi
            $0.titleFace = .song; $0.titleSize = .xiaoSan
            $0.lineSpacing = 1.5
        },
        Preset(id: "qingdao", title: "好戏青岛",
               detail: "标题方正小标宋小三号，正文仿宋小四号，1.5 倍行距；不能出现作者姓名、单位。") {
            $0.bodyFace = .fangSong; $0.bodySize = .xiaoSi
            $0.titleFace = .xiaoBiaoSong; $0.titleSize = .xiaoSan
            $0.lineSpacing = 1.5
            $0.anonymous = true
        },
        Preset(id: "qingteng", title: "青藤计划", detail: "Word，A4，四号宋体。") {
            $0.bodyFace = .song; $0.bodySize = .siHao
            $0.titleFace = .song; $0.titleSize = .siHao
            $0.lineSpacing = 1.5
        },
    ]

    /// 当前设置正好是哪一个写明的版式。
    var preset: Preset? {
        Self.presets.first { preset in
            var probe = self
            preset.apply(&probe)
            return probe == self
        }
    }
}

/// 征稿版剧本：作品名、AI 使用说明，然后一集接一集，每集另起一页。Word 版和 PDF
/// 都从这里的段落排出，版式一致。Word 自己分页，所以两份都不加 (MORE)／(CONT'D)，
/// 人物名、括注和场景标题跟下一段排在同一页。
enum ScreenplaySubmission {
    struct Episode {
        var heading: String
        var text: String
        var print: ManuscriptExport.EpisodePrint
    }

    struct Paragraph: Equatable {
        enum Role: Equatable {
            case title, byline, aiStatement, episode
            case element(FountainElementType, styleID: String, styleName: String)
        }

        var text: String
        var role: Role
        var face: ScreenplaySubmissionFormat.Face
        var size: Double
        var isBold = false
        var isItalic = false
        var alignment: NSTextAlignment = .left
        /// 离正文栏左边和右边的距离，磅。
        var leftIndent: CGFloat = 0
        var rightIndent: CGFloat = 0
        var spacingBefore: CGFloat = 0
        var spacingAfter: CGFloat = 0
        /// 和下一段排在同一页：场景标题、人物名、括注、集标题。
        var keepsWithNext = false
        var startsPage = false
    }

    enum Item: Equatable {
        case paragraph(Paragraph)
        /// 双人对白：左右两栏并排，不拆开。
        case dual(left: [Paragraph], right: [Paragraph], startsPage: Bool)
    }

    struct Layout {
        var title: String
        var format: ScreenplaySubmissionFormat
        var pageSize: CGSize
        var marginTop: CGFloat
        var marginBottom: CGFloat
        var marginLeft: CGFloat
        var marginRight: CGFloat
        var headerDistance: CGFloat
        var items: [Item]

        var columnWidth: CGFloat { pageSize.width - marginLeft - marginRight }
        /// 双人对白两栏之间的空白。
        static let dualGap: CGFloat = 24
    }

    /// 和下一段排在同一页的元素。
    private static let keptWithNext: Set<FountainElementType> = [
        .sceneHeading, .character, .dualDialogue, .parenthetical, .section, .shot,
    ]

    static func layout(title rawTitle: String, episodes: [Episode], format: ScreenplaySubmissionFormat) -> Layout {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "无题剧本" : rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = episodes.first?.print.document ?? ScreenplayDocumentOptions()
        var items: [Item] = []
        let line = CGFloat(format.bodySize.rawValue)
        func plain(_ text: String, _ role: Paragraph.Role, after: CGFloat) -> Paragraph {
            Paragraph(text: text, role: role, face: format.bodyFace, size: format.bodySize.rawValue,
                      alignment: .center, spacingAfter: after)
        }
        items.append(.paragraph(Paragraph(text: title, role: .title, face: format.titleFace,
                                          size: format.titleSize.rawValue, isBold: !format.titleFace.isDisplayFace,
                                          alignment: .center, spacingAfter: line, keepsWithNext: true)))
        let author = format.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !format.anonymous, !author.isEmpty {
            items.append(.paragraph(plain("编剧：" + author, .byline, after: line)))
        }
        if let statement = format.aiStatement {
            var paragraph = plain("AI 使用说明：" + statement, .aiStatement, after: line)
            paragraph.alignment = .left
            items.append(.paragraph(paragraph))
        }
        for (index, episode) in episodes.enumerated() {
            var heading = plain(episode.heading, .episode, after: 0)
            heading.isBold = true
            heading.keepsWithNext = true
            heading.startsPage = index > 0
            items.append(.paragraph(heading))
            items += elementItems(episode, document: episode.print.document, format: format)
        }
        let a4 = CGSize(width: ScreenplayDocumentOptions.a4Width, height: ScreenplayDocumentOptions.a4Height)
        let top = CGFloat(document.marginTop), bottom = CGFloat(document.marginBottom)
        let left = CGFloat(document.marginLeft), right = CGFloat(document.marginRight)
        let header = CGFloat(document.headerDistance)
        return Layout(title: title, format: format, pageSize: a4, marginTop: top, marginBottom: bottom,
                      marginLeft: left, marginRight: right, headerDistance: header, items: items)
    }

    /// 一集的正文段落，版式取打印版的元素样式，字体、字号和行距换成征稿要求的。
    private static func elementItems(_ episode: Episode, document: ScreenplayDocumentOptions,
                                     format: ScreenplaySubmissionFormat) -> [Item] {
        var page = document
        page.pageWidth = ScreenplayDocumentOptions.a4Width
        page.pageHeight = ScreenplayDocumentOptions.a4Height
        let sections = ScreenplayPrintRenderer.exportSections(
            text: episode.text, assignments: episode.print.assignments, styles: episode.print.styles,
            document: page, production: episode.print.production)
        let columnWidth = CGFloat(page.pageWidth - page.marginLeft - page.marginRight)
        func paragraph(_ source: ScreenplayPrintRenderer.ExportParagraph) -> Paragraph {
            let attributes = ScreenplayElementTypography.attributes(for: source.style, document: page)
            let style = attributes[.paragraphStyle] as? NSParagraphStyle ?? .default
            return Paragraph(text: source.text,
                             role: .element(source.type, styleID: source.style.id, styleName: source.style.displayName),
                             face: format.bodyFace, size: format.bodySize.rawValue,
                             isBold: source.style.isBold, isItalic: source.style.isItalic,
                             alignment: style.alignment,
                             leftIndent: min(style.headIndent, columnWidth - 36),
                             rightIndent: max(0, -style.tailIndent),
                             spacingBefore: CGFloat(source.style.spacingBefore),
                             spacingAfter: CGFloat(source.style.spacingAfter),
                             keepsWithNext: keptWithNext.contains(source.type))
        }
        /// 双人对白一栏里的段落：人物名居中，对白顶格，括注缩一点，和打印版一样。
        func column(_ source: ScreenplayPrintRenderer.ExportParagraph) -> Paragraph {
            var result = paragraph(source)
            result.leftIndent = source.type == .parenthetical ? 10.8 : 0
            result.rightIndent = 0
            if source.type == .character || source.type == .dualDialogue { result.alignment = .center }
            result.keepsWithNext = false
            return result
        }
        var items: [Item] = []
        for (sectionIndex, section) in sections.enumerated() {
            var index = 0
            var startsPage = sectionIndex > 0
            while index < section.count {
                if let pair = dualPair(at: index, in: section) {
                    items.append(.dual(left: section[index..<pair.right].map(column),
                                       right: section[pair.right..<pair.end].map(column), startsPage: startsPage))
                    index = pair.end
                } else {
                    var item = paragraph(section[index])
                    item.startsPage = startsPage
                    items.append(.paragraph(item))
                    index += 1
                }
                startsPage = false
            }
        }
        return items
    }

    /// 从 `index` 起的人物是双人对白的左边一人时，右边一人从哪里开始、两人到哪里结束。
    private static func dualPair(at index: Int, in section: [ScreenplayPrintRenderer.ExportParagraph])
        -> (right: Int, end: Int)? {
        guard section[index].type == .character else { return nil }
        var right = index + 1
        while right < section.count, [.dialogue, .parenthetical].contains(section[right].type) { right += 1 }
        guard right < section.count, section[right].type == .dualDialogue else { return nil }
        var end = right + 1
        while end < section.count, [.dialogue, .parenthetical].contains(section[end].type) { end += 1 }
        return (right, end)
    }

    /// 一集在征稿版里的标题：“第3集”，有自己的名字时“第3集　雨夜”。中间是全角空格：
    /// 中文字体把“·”排成全角，前后再加空格就太宽。
    static func heading(ordinal: Int, title rawTitle: String) -> String {
        let canonical = "第\(ordinal)集"
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty || title == canonical || title == "第 \(ordinal) 集" { return canonical }
        return title.hasPrefix(canonical) ? title : canonical + "\u{3000}" + title
    }

    /// 征稿常用的文件名：「赛事/平台名+类别+作品名+作者名+手机号」，空的项不写。
    static func fileName(parts: [String], fileExtension: String) -> String {
        let joined = parts
            .map { $0.replacingOccurrences(of: #"[\\/:*?"<>|]"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "+")
        return (joined.isEmpty ? ProductIdentity.displayName : joined) + "." + fileExtension
    }
}
