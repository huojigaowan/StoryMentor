import AppKit
import Foundation
import Testing
@testable import StoryMentor

/// Themes as data the author can copy and change (设置 › 标记), and 标记 the
/// author can redefine.
@MainActor
struct LibraryThemeMarkupTests {
    private func close(_ lhs: NSColor?, _ rhs: NSColor?, within tolerance: CGFloat = 0.01) -> Bool {
        guard let lhs = lhs?.usingColorSpace(.sRGB), let rhs = rhs?.usingColorSpace(.sRGB) else { return lhs == nil && rhs == nil }
        return abs(lhs.redComponent - rhs.redComponent) <= tolerance
            && abs(lhs.greenComponent - rhs.greenComponent) <= tolerance
            && abs(lhs.blueComponent - rhs.blueComponent) <= tolerance
            && abs(lhs.alphaComponent - rhs.alphaComponent) <= tolerance
    }

    /// Keeps the author's themes and markups as they were before a test.
    private func preservingStores(_ body: () throws -> Void) rethrows {
        let defaults = EditorPreferences.defaults
        let keys = [EditorThemeStore.customKey, LibraryMarkupStore.customKey, LibraryMarkupStore.activeKey]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            EditorThemeStore.shared.reload()
            LibraryMarkupStore.shared.reload()
        }
        try body()
    }

    @Test func hexColoursKeepTheirAlpha() throws {
        let highlight = try #require(ThemeColorPair.color(hex: "#FFE27A8C"))
        #expect(abs(highlight.alphaComponent - 0.55) < 0.01)
        #expect(ThemeColorPair.hex(highlight) == "#FFE27A8C")
        #expect(ThemeColorPair.hex(try #require(ThemeColorPair.color(hex: "202126"))) == "#202126")
        for bad in ["", "#FFF", "#GGGGGG", "#FFE27A8"] { #expect(ThemeColorPair.color(hex: bad) == nil, "\(bad)") }
    }

    @Test func builtInThemesKeepTheirIDsAndUlyssesStyles() {
        #expect(EditorTheme.builtIn.map(\.id) == ["d26", "d26Mono", "d22", "freestraction", "solarized", "yosemite", "simple"])
        #expect(EditorTheme.builtIn.allSatisfy { $0.isBuiltIn })
        let d26 = EditorTheme.d26
        #expect(d26.style(.heading1).size == .xxxxl)
        #expect(d26.style(.heading2).size == .xl)
        #expect(d26.style(.quote).size == .l)
        #expect(EditorTheme.d22.style(.heading1).size == .xxxl)
        #expect(d26.background.light == "#FFFFFF" && d26.background.dark == "#202126")
        // Solarized's 标记 table: the two smallest headings plain, 重点 bold and italic.
        let solarized = EditorTheme.solarized
        #expect(solarized.style(.heading4).bold)
        #expect(!solarized.style(.heading5).bold && !solarized.style(.heading6).bold)
        #expect(solarized.style(.emphasis).bold && solarized.style(.emphasis).italic)
        #expect(solarized.style(.delete).strikethrough)
        // Only Freestraction and Yosemite give quotes a band in light.
        let banded = EditorTheme.builtIn.filter { $0.style(.quote).highlight.light != nil }.map(\.id)
        #expect(banded == ["freestraction", "yosemite"])
        // An unknown theme falls back to D26.
        #expect(EditorThemeStore.shared.theme("gone").id == "d26")
    }

    @Test func aCopiedThemeCanBeChangedKeptAndShared() throws {
        try preservingStores {
            let store = EditorThemeStore.shared
            let copy = store.addCopy(of: .solarized)
            #expect(copy.title == "Solarized 副本")
            #expect(!copy.isBuiltIn && copy.id.hasPrefix("custom-"))
            #expect(store.addCopy(of: .solarized).title == "Solarized 副本 2")
            var changed = copy
            changed.styles[.strong]?.text = ThemeColorPair(light: "#C0392B", dark: "#E74C3C")
            changed.styles[.strong]?.italic = true
            store.update(changed)
            // Built-in themes never change.
            var locked = EditorTheme.d26
            locked.background.light = "#000000"
            store.update(locked)
            #expect(store.theme("d26").background.light == "#FFFFFF")

            store.reload()
            let kept = store.theme(copy.id)
            #expect(kept.style(.strong).text.light == "#C0392B")
            #expect(kept.style(.strong).italic)

            let file = try store.fileData(kept)
            let imported = try store.importTheme(file)
            #expect(imported.id != kept.id)
            #expect(imported.title == "Solarized 副本（导入）")
            #expect(imported.styles == kept.styles)
            #expect(throws: (any Error).self) { try store.importTheme(Data("不是主题".utf8)) }

            store.delete(copy.id)
            #expect(!store.contains(copy.id))
        }
    }

    @Test func theEditorSetsEachDefinitionAsTheThemeSays() throws {
        var theme = EditorTheme.d26.copy(titled: "试")
        theme.styles[.strong] = ThemeStyle(mark: ThemeColorPair(light: "#00FF00"), text: ThemeColorPair(light: "#FF0000"),
                                           bold: true, italic: true)
        theme.styles[.quote]?.highlight = ThemeColorPair(light: "#EEEEEE")
        theme.styles[.heading2]?.underline = true
        let style = LibraryTextStyle(theme: theme, isDark: false, fontName: "", fontSize: 15, lineHeight: 1.5,
                                     paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 64)
        let styler = LibraryTextStyler(style: style)
        let storage = NSTextStorage(string: "雨 **夜** 来\n> 引用\n## 小标题")
        styler.restyle(storage, around: nil)
        let text = storage.string as NSString

        let bold = text.range(of: "夜").location
        #expect(close(storage.attribute(.foregroundColor, at: bold, effectiveRange: nil) as? NSColor,
                      ThemeColorPair.color(hex: "#FF0000")))
        #expect((storage.attribute(.obliqueness, at: bold, effectiveRange: nil) as? CGFloat ?? 0) > 0.1)
        let font = try #require(storage.attribute(.font, at: bold, effectiveRange: nil) as? NSFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
        let mark = text.range(of: "**").location
        #expect(close(storage.attribute(.foregroundColor, at: mark, effectiveRange: nil) as? NSColor,
                      ThemeColorPair.color(hex: "#00FF00")))

        let quote = text.range(of: "引用").location
        #expect(close(storage.attribute(.libraryLineBand, at: quote, effectiveRange: nil) as? NSColor,
                      ThemeColorPair.color(hex: "#EEEEEE")))
        #expect(storage.attribute(.libraryLineBand, at: 0, effectiveRange: nil) == nil)

        let heading = text.range(of: "小标题").location
        #expect(storage.attribute(.underlineStyle, at: heading, effectiveRange: nil) != nil)
        #expect(storage.attribute(.underlineStyle, at: text.range(of: "##").location, effectiveRange: nil) == nil)
        let headingFont = try #require(storage.attribute(.font, at: heading, effectiveRange: nil) as? NSFont)
        #expect(abs(headingFont.pointSize - 15 * ThemeSize.xl.scale) < 0.5)
    }

    /// As in Ulysses: marks small beside the words, a large heading's mark
    /// small in the margin, a link or image showing only its words (its
    /// address read as their tooltip), a divider's marks in the margin.
    @Test func marksSitSmallAndAddressesStayOutOfSight() throws {
        let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15, lineHeight: 1.5,
                                     paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 64)
        let styler = LibraryTextStyler(style: style)
        let storage = NSTextStorage(string: "雨 ==夜== 见 [信](https://example.com) 和 [[林舟|他]] ![图](attachment:ABC)\n## 小标题\n---\n尾")
        styler.restyle(storage, around: nil)
        let text = storage.string as NSString
        func size(_ location: Int) -> CGFloat {
            (storage.attribute(.font, at: location, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        }

        #expect(size(text.range(of: "==").location) < 15 * 0.7)
        #expect(size(text.range(of: "夜").location) == 15)
        #expect(size(text.range(of: "信").location) == 15)
        let address = text.range(of: "(https://example.com)")
        #expect(size(address.location) < 0.1)
        #expect(storage.attributedSubstring(from: address).size().width < 1)
        #expect(size(text.range(of: "林舟|").location) < 0.1)
        #expect(size(text.range(of: "(attachment:ABC)").location) < 0.1)
        #expect(storage.attribute(.toolTip, at: text.range(of: "信").location, effectiveRange: nil) as? String
                == "https://example.com")
        #expect(storage.attribute(.toolTip, at: text.range(of: "他").location, effectiveRange: nil) as? String == "林舟")
        // The caret coming to a link does not set the line again.
        styler.restyle(storage, around: NSRange(location: text.range(of: "信").location, length: 0))
        #expect(size(address.location) < 0.1)

        // D26's large heading: its mark hangs small.
        #expect(size(text.range(of: "##").location) < 15)
        #expect(size(text.range(of: "小标题").location) > 15)
        // A divider: small marks left of the column; the editor draws the rule.
        let divider = text.range(of: "---")
        #expect(size(divider.location) < 15)
        #expect(storage.attribute(.libraryDivider, at: divider.location, effectiveRange: nil) != nil)
        #expect(storage.attribute(.libraryDivider, at: text.range(of: "尾").location, effectiveRange: nil) == nil)
        let paragraph = try #require(storage.attribute(.paragraphStyle, at: divider.location, effectiveRange: nil)
                                     as? NSParagraphStyle)
        #expect(paragraph.firstLineHeadIndent < style.gutter)
        // Typing beside a mark takes the words' font.
        let typing = try #require(storage.attribute(.libraryMarkTyping, at: text.range(of: "==").location,
                                                    effectiveRange: nil) as? LibraryMarkTyping)
        #expect(typing.font.pointSize == 15)
    }

    // MARK: 标记

    @Test func eachMarkupReadsItsOwnTags() {
        let xl = LibraryMarkupRegistry.Compiled(.markdownXL)
        let plain = LibraryMarkupRegistry.Compiled(.markdown)
        let sample = "::亮:: ||改|| ++注++ **粗** _重_" as NSString
        let range = NSRange(location: 0, length: sample.length)
        let xlKinds = MarkdownXL.inlineSpans(in: sample, range: range, markup: xl).map(\.kind)
        #expect(xlKinds == [.highlight, .delete, .comment, .strong, .emphasis])
        let plainKinds = MarkdownXL.inlineSpans(in: sample, range: range, markup: plain).map(\.kind)
        #expect(plainKinds == [.strong, .emphasis])

        var mine = LibraryMarkupSet.markdownXL.copy(titled: "我的")
        mine.tags[.highlight] = ["^^"]
        mine.tags[.commentBlock] = ["//"]
        let compiled = LibraryMarkupRegistry.Compiled(mine)
        let custom = "^^亮^^ ::不是::" as NSString
        let spans = MarkdownXL.inlineSpans(in: custom, range: NSRange(location: 0, length: custom.length), markup: compiled)
        #expect(spans.map(\.kind) == [.highlight])
        #expect(custom.substring(with: spans[0].contentRange) == "亮")
        let line = "// 旁注" as NSString
        #expect(MarkdownXL.blocks(in: line, markup: compiled).first?.kind == .commentBlock)
        #expect(MarkdownXL.blocks(in: line, markup: xl).first?.kind == .paragraph)
    }

    @Test func convertingRewritesTagsAndKeepsTheRest() {
        var mine = LibraryMarkupSet.markdownXL.copy(titled: "我的")
        mine.tags[.highlight] = ["^^"]
        mine.tags[.strong] = ["*!"]
        mine.tags[.commentBlock] = ["//"]
        let text = "# 第一章\n\n**雨**落在::屋檐::上。[[人物]] #线索\n%% 记得改\n`代码 **不动**`"
        let converted = mine.converting(text, from: .markdownXL)
        #expect(converted == "# 第一章\n\n*!雨*!落在^^屋檐^^上。[[人物]] #线索\n// 记得改\n`代码 **不动**`")
        // And back again.
        #expect(LibraryMarkupSet.markdownXL.converting(converted, from: mine)
                == "# 第一章\n\n**雨**落在::屋檐::上。[[人物]] #线索\n%% 记得改\n`代码 **不动**`")
        // Markdown has no 注释: those tags stay as they were.
        #expect(LibraryMarkupSet.markdown.converting("++注++ __粗__", from: .markdownXL) == "++注++ **粗**")
    }

    @Test func ownTagsHoldingAnAsteriskAreReadBeforeCMarksEmphasis() {
        var mine = LibraryMarkupSet.markdownXL.copy(titled: "我的")
        mine.tags[.strong] = ["*!"]
        let line = #"[网址](https://example.com/*!a*!) *!粗*! \*!不是*!"# as NSString
        let spans = MarkdownXL.inlineSpans(in: line, range: NSRange(location: 0, length: line.length),
                                           markup: LibraryMarkupRegistry.Compiled(mine))
        #expect(spans.map(\.kind) == [.link, .strong])
        #expect(spans.first?.target == "https://example.com/*!a*!")
    }

    @Test func tagsThatWouldBreakTheTextAreRefused() {
        let set = LibraryMarkupSet.markdownXL
        #expect(set.problem(with: "", for: .highlight) == .empty)
        #expect(set.problem(with: "^^^^", for: .highlight) == .tooLong)
        #expect(set.problem(with: "aa", for: .highlight) == .reserved)
        #expect(set.problem(with: "[[", for: .highlight) == .reserved)
        #expect(set.problem(with: "|", for: .highlight) == .reserved)
        #expect(set.problem(with: "**", for: .highlight) == .taken(.strong))
        #expect(set.problem(with: "::", for: .highlight) == nil)
        #expect(set.problem(with: "^^", for: .highlight) == nil)
    }

    @Test func choosingAMarkupRecountsAndWritesItsTags() throws {
        try preservingStores {
            let store = LibraryMarkupStore.shared
            let before = store.revision
            store.activate(LibraryMarkupSet.markdown.id)
            #expect(store.revision > before)
            #expect(LibraryMarkupRegistry.active.set.id == "markdown")
            #expect(!LibraryMarkup.highlight.isAvailable)
            #expect(LibraryMarkup.emphasis.inlineMarks?.open == "*")
            #expect(TextStatistics(markdown: "::亮::").characters == 5)

            let mine = store.addCopy(of: .markdownXL)
            #expect(store.activeID == mine.id)
            #expect(mine.title == "自定义标记")
            var changed = mine
            changed.tags[.highlight] = ["^^"]
            store.update(changed)
            #expect(LibraryMarkup.highlight.inlineMarks?.open == "^^")
            #expect(TextStatistics(markdown: "^^亮^^").characters == 1)
            store.delete(mine.id)
            #expect(store.activeID == LibraryMarkupSet.markdownXL.id)
        }
        #expect(LibraryMarkupRegistry.active.set.id == LibraryMarkupStore.shared.activeID)
    }
}
