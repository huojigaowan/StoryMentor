import AppKit
import Foundation
import PDFKit
import SwiftData
import Testing
@testable import StoryMentor

/// The 正文 paper and ink follow the 文库's theme; PDF export stays white.
@MainActor
struct PaperColorTests {
    private func components(_ color: NSColor) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        return (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
    }

    private func close(_ lhs: NSColor, _ rhs: NSColor, within tolerance: CGFloat = 0.02) -> Bool {
        let a = components(lhs), b = components(rhs)
        return abs(a.red - b.red) <= tolerance && abs(a.green - b.green) <= tolerance && abs(a.blue - b.blue) <= tolerance
    }

    @Test func thePaperAndInkComeFromTheLibraryTheme() throws {
        for theme in EditorTheme.builtIn {
            for dark in [false, true] {
                let palette = theme.palette(dark: dark)
                let paper = ScreenplayPaperColor.theme(theme, dark: dark)
                #expect(close(paper.paper, palette.background), "\(theme.title) \(dark)")
                let ink = try #require(paper.ink)
                #expect(close(ink, palette.text), "\(theme.title) \(dark) ink")
            }
        }
        #expect(ScreenplayPaperColor.theme(.d26, dark: false) .isWhite)
        #expect(ScreenplayPaperColor.theme(.solarized, dark: false).hex == "#FEF7E3")
        let night = ScreenplayPaperColor.theme(.d26, dark: true)
        #expect(night.hex == "#202126")
        #expect(night.isDark)
        #expect(night.inkHex == "#E9E8EA")
    }

    /// A document still in the default black takes the theme's ink, so the
    /// text reads on a dark page; an ink the author chose stays.
    @Test func theInkFollowsTheThemeOnlyWhileTheDocumentKeepsBlack() throws {
        let night = ScreenplayPaperColor.theme(.d26, dark: true)
        let themed = try #require(night.ink)
        for black in ["#000000", "000000", " #000000 ", ""] {
            #expect(close(night.ink(for: black), themed), "\(black)")
        }
        #expect(close(night.ink(for: "#3355AA"), NSColor(srgbRed: 0x33 / 255, green: 0x55 / 255, blue: 0xAA / 255, alpha: 1)))
        // Without a theme ink the document's colour is used as it is.
        #expect(close(ScreenplayPaperColor.white.ink(for: "#000000"), .black))
        #expect(close(night.caret, .controlAccentColor))
        var follows = night
        follows.caretUsesInk = true
        #expect(close(follows.caret, themed))
    }

    @Test func aColourBecomesOpaqueSRGB() throws {
        let picked = try #require(ScreenplayPaperColor(NSColor(displayP3Red: 0.8, green: 0.9, blue: 1, alpha: 0.4)))
        #expect(picked.paper.alphaComponent == 1)
        #expect(close(picked.paper, NSColor(displayP3Red: 0.8, green: 0.9, blue: 1, alpha: 1), within: 0.01))
        #expect(ScreenplayPaperColor(NSColor(white: 1, alpha: 1)) == .white)
        #expect(ScreenplayPaperColor(NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))) == nil)
        for bad in ["", "#FFF", "#GGGGGG", "+FFFFF", "#DDE8F3FF"] {
            #expect(ScreenplayPaperColor(hex: bad) == nil, "\(bad)")
        }
    }

    @Test func theRuleAndOutlineShowOnLightAndDarkPaper() {
        let papers = EditorTheme.builtIn.flatMap { theme in
            [ScreenplayPaperColor.theme(theme, dark: false), ScreenplayPaperColor.theme(theme, dark: true)]
        } + [ScreenplayPaperColor(red: 0, green: 0, blue: 0)]
        for paper in papers {
            for line in [paper.pageRule, paper.pageBorder] {
                let rgb = line.usingColorSpace(.sRGB) ?? line
                func over(_ value: CGFloat, _ base: Int) -> Int {
                    Int(((value * rgb.alphaComponent + CGFloat(base) / 255 * (1 - rgb.alphaComponent)) * 255).rounded())
                }
                let drawn = ScreenplayPaperColor(red: over(rgb.redComponent, paper.red),
                                                 green: over(rgb.greenComponent, paper.green),
                                                 blue: over(rgb.blueComponent, paper.blue))
                let (light, dark) = (max(drawn.luminance, paper.luminance), min(drawn.luminance, paper.luminance))
                #expect((light + 0.05) / (dark + 0.05) > 1.2, "\(paper.hex) line \(drawn.hex)")
            }
        }
    }

    @Test func thePaperDrawsTheChosenColour() throws {
        let frame = NSRect(x: 0, y: 0, width: 960, height: 900)
        let view = ScreenplayPaperTextView.makeTextKit2(frame: frame)
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.usesContinuousScroll = true
        view.string = "内. 茶馆 - 日\n\n掌柜擦着桌子。"
        view.frame = frame
        view.layoutSubtreeIfNeeded()
        let papers = [ScreenplayPaperColor.theme(.solarized, dark: false), ScreenplayPaperColor.theme(.simple, dark: false),
                      .white, ScreenplayPaperColor.theme(.solarized, dark: true)]
        for color in papers {
            view.paperColor = color
            #expect(view.backgroundColor == color.paper)
            let bounds = view.bounds
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: bounds))
            view.cacheDisplay(in: bounds, to: bitmap)
            let paper = view.continuousPaperRect
            #expect(paper.width > 500 && bounds.height > 250)
            let scale = CGFloat(bitmap.pixelsWide) / bounds.width
            // Inside the sheet, below the two lines of text.
            let row = Int((bounds.height - 40) * scale)
            let sampled = try #require(bitmap.colorAt(x: Int(paper.midX * scale), y: row))
            #expect(close(sampled, color.paper), "\(color.hex) drew \(sampled)")
            // Outside the sheet the workspace shows, not the paper.
            let margin = try #require(bitmap.colorAt(x: Int((paper.minX / 2) * scale), y: row))
            #expect(!close(margin, color.paper), "\(color.hex) margin \(margin)")
        }
    }

    @Test func pdfExportStaysWhiteWhicheverThemeIsChosen() throws {
        // The store the app's own views read while it hosts the tests.
        let store = try #require(UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview"))
        let key = EditorPreferences.themeKey
        let saved = store.object(forKey: key)
        defer {
            if let saved { store.set(saved, forKey: key) } else { store.removeObject(forKey: key) }
        }
        store.set(EditorTheme.solarized.id, forKey: key)

        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "白纸")
        container.mainContext.insert(project)
        let episode = StoryEpisode(ordinal: 1, title: "")
        episode.bodyText = "内. 茶馆 - 日\n\n掌柜擦着桌子。\n\n掌柜\n客官里边请。"
        episode.project = project
        project.episodes.append(episode)
        container.mainContext.insert(episode)
        project.activeEpisodeID = episode.id
        project.screenplayText = episode.bodyText

        let file = ManuscriptExport.episodeFile(project: project, episode: episode, names: [])
        let page = try #require(PDFDocument(data: file.data)?.page(at: 0))
        let image = page.thumbnail(of: NSSize(width: 298, height: 421), for: .mediaBox)
        let cg = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cg)
        // A corner of the page and a point in the side margin.
        for (x, y) in [(3, 3), (bitmap.pixelsWide - 4, bitmap.pixelsHigh / 2)] {
            let sampled = try #require(bitmap.colorAt(x: x, y: y))
            #expect(close(sampled, .white), "PDF pixel \(x),\(y) is \(sampled)")
        }
    }

    /// A colour picked for a theme in 设置 goes to the colour well only.
    /// AppKit sends it to the focused text too, and loads the ink under the
    /// caret into the panel; either would paint the selected lines or turn
    /// the colour being edited into the colour of the text.
    @Test func aThemeColourPickedInSettingsTouchesNeitherTheScriptNorTheSheet() throws {
        let frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ScreenplayPaperTextView.makeTextKit2(frame: frame)
        view.isRichText = true
        view.string = "内. 茶馆 - 日\n\n掌柜擦着桌子。"
        view.textColor = ScreenplayEditorPalette.primaryText
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 0, length: 4))
        let panel = NSColorPanel.shared
        defer {
            panel.close()
            window.close()
        }
        panel.orderFront(nil)
        panel.color = NSColor(srgbRed: 0.8, green: 0.9, blue: 1, alpha: 1)

        view.changeColor(panel)
        let ink = try #require(view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        #expect(close(ink, ScreenplayEditorPalette.primaryText), "the heading took \(ink)")
        #expect(view.undoManager?.canUndo != true)

        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.updateFontPanel()
        #expect(close(panel.color, NSColor(srgbRed: 0.8, green: 0.9, blue: 1, alpha: 1)), "the panel took \(panel.color)")

        // The 文库 sheet keeps the theme's colours too.
        let sheet = LibraryTextView.make()
        sheet.string = "# 雨夜"
        sheet.textStorage?.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: 4))
        sheet.setSelectedRange(NSRange(location: 0, length: 4))
        sheet.changeColor(panel)
        let sheetInk = try #require(sheet.textStorage?.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor)
        #expect(close(sheetInk, .black), "the sheet took \(sheetInk)")
    }

    /// 并排 can leave a 资料 entry in focus while the paper colour is picked;
    /// that entry must not take the colour either.
    @Test func aMaterialEntryNeverTakesAPickedColour() throws {
        let view = MaterialPaperTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        view.isRichText = false
        view.string = "顾府：规矩大，晨昏定省。"
        view.textColor = .black
        view.setSelectedRange(NSRange(location: 0, length: 2))
        let well = NSColorWell(frame: .zero)
        well.color = .systemRed
        view.changeColor(well)
        let ink = try #require(view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
        #expect(close(ink, .black), "the entry took \(ink)")
    }
}
