import Foundation

// 宏是作者在“工具 → 宏”里写下的整段文字，插入时原样放进正文。
struct ScreenplayMacro: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String = "新宏"
    var text: String = ""
    var key: String = "⌥0"
    var element = "General"
    var transitionTo = "None"
    var alias = ""
    var matchCase = false
    var wholeWord = false
    var confirmBeforeExpansion = false
    private enum CodingKeys: String, CodingKey { case id,name,text,key,element,transitionTo,alias,matchCase,wholeWord,confirmBeforeExpansion }
    init() {}
    init(id: UUID = UUID(), name: String = "新宏", text: String = "", key: String = "⌥0", element: String = "General", transitionTo: String = "None", alias: String = "", matchCase: Bool = false, wholeWord: Bool = false, confirmBeforeExpansion: Bool = false) {
        self.id=id; self.name=name; self.text=text; self.key=key; self.element=element; self.transitionTo=transitionTo; self.alias=alias; self.matchCase=matchCase; self.wholeWord=wholeWord; self.confirmBeforeExpansion=confirmBeforeExpansion
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(), name: try c.decodeIfPresent(String.self, forKey: .name) ?? "新宏", text: try c.decodeIfPresent(String.self, forKey: .text) ?? "", key: try c.decodeIfPresent(String.self, forKey: .key) ?? "⌥0", element: try c.decodeIfPresent(String.self, forKey: .element) ?? "General", transitionTo: try c.decodeIfPresent(String.self, forKey: .transitionTo) ?? "None", alias: try c.decodeIfPresent(String.self, forKey: .alias) ?? "", matchCase: try c.decodeIfPresent(Bool.self, forKey: .matchCase) ?? false, wholeWord: try c.decodeIfPresent(Bool.self, forKey: .wholeWord) ?? false, confirmBeforeExpansion: try c.decodeIfPresent(Bool.self, forKey: .confirmBeforeExpansion) ?? false)
    }
}

struct ScreenplayBookmark: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String = "书签"
    var location: Int = 0
}

/// Persistent document-level settings shared by the editor and all delivery renderers.
struct ScreenplayDocumentOptions: Codable, Equatable {
    /// A4 in points. The page standard for new documents and the editor sheet.
    static let a4Width: Double = 595.28
    static let a4Height: Double = 841.89

    var projectFormat: StoryProjectFormat?
    var pageWidth: Double = a4Width
    var pageHeight: Double = a4Height
    var marginTop: Double = 72
    var marginBottom: Double = 72
    var marginLeft: Double = 108
    var marginRight: Double = 72
    var headerLeft = ""
    var headerCenter = ""
    var headerRight = "{page}"
    var footerLeft = ""
    var footerCenter = ""
    var footerRight = ""
    var headerDistance: Double = 36
    var footerDistance: Double = 36
    var headerFontName = "Courier"
    var headerFontSize: Double = 12
    var continuedFontName = "Courier"
    var continuedFontSize: Double = 12
    var firstPageNumber = 1
    var showPageNumberOnFirstPage = false
    var watermarkText = ""
    var watermarkOpacity: Double = 0.18
    var watermarkAngle: Double = -35
    var watermarkSize: Double = 48
    var titlePageText = ""
    var titlePageEnabled = false
    var moreText = "(MORE)"
    var continuedText = "(CONT'D)"
    var automaticMores = true
    var automaticContinueds = true
    var automaticCharacterContinueds = true
    var sceneContinuedTop = "(CONTINUED:)"
    var sceneContinuedBottom = "(CONTINUED)"
    var smartTypeEnabled = true
    var smartTypeEntries: [String: [String]] = [
        "characters": [], "locations": [], "times": [], "intExt": [],
        "extensions": [], "transitions": []
    ]
    var macros: [ScreenplayMacro] = []
    var bookmarks: [ScreenplayBookmark] = []
    /// 无对白人物：不说话但要出现在演员表和人物报告里。
    var nonSpeakingCharacters: [String] = []
    /// 文档标签，例如“初稿”“修订稿 A”，打印时写在页眉中间。
    var documentLabel = ""
    /// 人物高亮：这些人物的人物行在编辑器和打印稿中被底色标出。
    var highlightedCharacters: [String] = []
    /// 跟踪更改：开启后记住上一次接受时的正文，与当前正文对比。
    var trackChangesEnabled = false
    var trackBaseline = ""
    var lineSpacing = "Normal"
    var paperType = "A4"
    var smartQuotes = false
    var breakAtSentences = false
    /// 空串表示「未指定」，由 ScreenplayEditorPalette 提供护眼底色。
    var pageColorHex = ""
    var textColorHex = "#000000"
    var invisiblesColorHex = "#808080"
    var keepColorsInPDF = false
    var showHeader = true
    var showHeaderOnFirstPage = false
    var showFooter = false
    var showFooterOnFirstPage = false
    var smartTypeAutoPosition = true
    var smartTypeAlphabetical = true
    var smartTypeGuessNextCharacter = false
    var smartTypeTabToExtension = false
    var continuedPageNumbers = false
    var targetScriptLength = 120
    var storyPlan = ScreenplayStoryPlan()

    private enum CodingKeys: String, CodingKey {
        case projectFormat
        case storyPlan
        case nonSpeakingCharacters, documentLabel, highlightedCharacters, trackChangesEnabled, trackBaseline
        case pageWidth,pageHeight,marginTop,marginBottom,marginLeft,marginRight
        case headerLeft,headerCenter,headerRight,footerLeft,footerCenter,footerRight
        case headerDistance,footerDistance,headerFontName,headerFontSize,continuedFontName,continuedFontSize,firstPageNumber,showPageNumberOnFirstPage
        case watermarkText,watermarkOpacity,watermarkAngle,watermarkSize,titlePageText,titlePageEnabled
        case moreText,continuedText,automaticMores,automaticContinueds,automaticCharacterContinueds,sceneContinuedTop,sceneContinuedBottom,smartTypeEnabled,smartTypeEntries,macros,bookmarks
        case lineSpacing,paperType,smartQuotes,breakAtSentences,pageColorHex,textColorHex,invisiblesColorHex,keepColorsInPDF,showHeader,showHeaderOnFirstPage,showFooter,showFooterOnFirstPage
        case smartTypeAutoPosition,smartTypeAlphabetical,smartTypeGuessNextCharacter,smartTypeTabToExtension,continuedPageNumbers,targetScriptLength
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projectFormat = try c.decodeIfPresent(StoryProjectFormat.self, forKey: .projectFormat)
        storyPlan = try c.decodeIfPresent(ScreenplayStoryPlan.self, forKey: .storyPlan) ?? ScreenplayStoryPlan()
        func d<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        pageWidth=d(.pageWidth,Self.a4Width); pageHeight=d(.pageHeight,Self.a4Height); marginTop=d(.marginTop,72); marginBottom=d(.marginBottom,72); marginLeft=d(.marginLeft,108); marginRight=d(.marginRight,72)
        headerLeft=d(.headerLeft,""); headerCenter=d(.headerCenter,""); headerRight=d(.headerRight,"{page}"); footerLeft=d(.footerLeft,""); footerCenter=d(.footerCenter,""); footerRight=d(.footerRight,"")
        headerDistance=d(.headerDistance,36); footerDistance=d(.footerDistance,36); headerFontName=d(.headerFontName,"Courier"); headerFontSize=d(.headerFontSize,12); continuedFontName=d(.continuedFontName,"Courier"); continuedFontSize=d(.continuedFontSize,12); firstPageNumber=d(.firstPageNumber,1); showPageNumberOnFirstPage=d(.showPageNumberOnFirstPage,false)
        watermarkText=d(.watermarkText,""); watermarkOpacity=d(.watermarkOpacity,0.18); watermarkAngle=d(.watermarkAngle,-35); watermarkSize=d(.watermarkSize,48); titlePageText=d(.titlePageText,""); titlePageEnabled=d(.titlePageEnabled,false)
        moreText=d(.moreText,"(MORE)"); continuedText=d(.continuedText,"(CONT'D)"); automaticMores=d(.automaticMores,true); automaticContinueds=d(.automaticContinueds,true); automaticCharacterContinueds=d(.automaticCharacterContinueds,true); sceneContinuedTop=d(.sceneContinuedTop,"(CONTINUED:)"); sceneContinuedBottom=d(.sceneContinuedBottom,"(CONTINUED)"); smartTypeEnabled=d(.smartTypeEnabled,true)
        nonSpeakingCharacters=d(.nonSpeakingCharacters,[]); documentLabel=d(.documentLabel,""); highlightedCharacters=d(.highlightedCharacters,[]); trackChangesEnabled=d(.trackChangesEnabled,false); trackBaseline=d(.trackBaseline,"")
        smartTypeEntries=d(.smartTypeEntries, ["characters":[],"locations":[],"times":[],"intExt":[],"extensions":[],"transitions":[]]); macros=d(.macros,[]); bookmarks=d(.bookmarks,[])
        lineSpacing=d(.lineSpacing,"Normal"); paperType=d(.paperType,"A4"); smartQuotes=d(.smartQuotes,false); breakAtSentences=d(.breakAtSentences,false); pageColorHex=d(.pageColorHex,""); textColorHex=d(.textColorHex,"#000000"); invisiblesColorHex=d(.invisiblesColorHex,"#808080"); keepColorsInPDF=d(.keepColorsInPDF,false); showHeader=d(.showHeader,true); showHeaderOnFirstPage=d(.showHeaderOnFirstPage,false); showFooter=d(.showFooter,false); showFooterOnFirstPage=d(.showFooterOnFirstPage,false)
        smartTypeAutoPosition=d(.smartTypeAutoPosition,true); smartTypeAlphabetical=d(.smartTypeAlphabetical,true); smartTypeGuessNextCharacter=d(.smartTypeGuessNextCharacter,false); smartTypeTabToExtension=d(.smartTypeTabToExtension,false); continuedPageNumbers=d(.continuedPageNumbers,false); targetScriptLength=d(.targetScriptLength,120)
        // 存量的纯白默认值由 ProjectPersistenceStore.migrateLegacyWhitePageColors
        // 做一次性迁移。这里不能每次解码都归一化，否则用户主动选的纯白永远存不下。
    }

    /// 短剧曾经把整页改成 A4、48 磅边距。纸张仍是那套预设时，回到默认的
    /// A4 与 Final Draft 标准边距。页眉文字、项目类型和 MORE 开关保留。
    func migratingShortDramaSheet() -> ScreenplayDocumentOptions {
        let isShortDramaSheet = abs(pageWidth - 595.28) < 0.05
            && abs(pageHeight - 841.89) < 0.05
            && abs(marginLeft - 48) < 0.05
            && abs(marginRight - 48) < 0.05
            && abs(marginTop - 54) < 0.05
            && abs(marginBottom - 48) < 0.05
        guard isShortDramaSheet else { return self }
        var copy = self
        let defaults = ScreenplayDocumentOptions()
        copy.pageWidth = defaults.pageWidth
        copy.pageHeight = defaults.pageHeight
        copy.marginTop = defaults.marginTop
        copy.marginBottom = defaults.marginBottom
        copy.marginLeft = defaults.marginLeft
        copy.marginRight = defaults.marginRight
        copy.paperType = defaults.paperType
        if copy.headerFontName == "PingFang SC", copy.headerFontSize < 12 {
            copy.headerFontSize = 12
        }
        return copy
    }

    /// The page used to default to US Letter. A document still on that exact,
    /// untouched size moves to A4; margins stay as they were, and any page
    /// size the author chose themselves is left alone.
    func migratingDefaultLetterToA4() -> ScreenplayDocumentOptions {
        guard abs(pageWidth - 612) < 0.05, abs(pageHeight - 792) < 0.05 else { return self }
        var copy = self
        copy.pageWidth = Self.a4Width
        copy.pageHeight = Self.a4Height
        if copy.paperType == "US Letter" { copy.paperType = "A4" }
        return copy
    }
}
