import AppKit
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayPaperDrawingTests {
    /// Typing redraws one line at a time, and a line's rect often starts or
    /// ends partway through a pixel. Those partial redraws used to leave thin
    /// dark lines across the paper. Each one must leave the paper untouched.
    @Test func partialRedrawsAtFractionalEdgesLeaveNoLinesAcrossThePaper() throws {
        let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        view.zoomScale = 0.75
        #expect(view.usesContinuousScroll)
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        view.drawBackground(in: view.bounds)
        // Line-sized redraws with fractional edges, clipped the way AppKit clips.
        for rect in [NSRect(x: 0, y: 100.3, width: 800, height: 20.4),
                     NSRect(x: 0, y: 160.6, width: 800, height: 0.8),
                     NSRect(x: 230.5, y: 210.25, width: 3.5, height: 17.5),
                     NSRect(x: 0, y: 301.7, width: 800, height: 33.33)] {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath.clip(rect)
            view.drawBackground(in: rect)
            NSGraphicsContext.restoreGraphicsState()
        }
        NSGraphicsContext.restoreGraphicsState()

        let paper = try #require(rep.colorAt(x: 400, y: 5))
        let margin = try #require(rep.colorAt(x: 5, y: 5))
        #expect(!same(paper, margin), "paper and margin colours must differ for this test to mean anything")
        for x in [232, 400, 600] {
            for y in 0..<400 {
                let pixel = try #require(rep.colorAt(x: x, y: y))
                #expect(same(pixel, paper), "seam at x=\(x) y=\(y)")
            }
        }
        for y in 0..<400 {
            let pixel = try #require(rep.colorAt(x: 5, y: y))
            #expect(same(pixel, margin), "margin changed at y=\(y)")
        }
    }

    @Test func thePageIsA4AndOldUntouchedLetterDocumentsMoveToIt() {
        let fresh = ScreenplayDocumentOptions()
        #expect(fresh.pageWidth == 595.28)
        #expect(fresh.pageHeight == 841.89)
        #expect(fresh.paperType == "A4")
        #expect(ScreenplayPageGeometry().width == 595.28)
        #expect(ScreenplayPageGeometry().height == 841.89)

        var letter = ScreenplayDocumentOptions()
        letter.pageWidth = 612
        letter.pageHeight = 792
        letter.paperType = "US Letter"
        letter.marginLeft = 90
        let moved = letter.migratingDefaultLetterToA4()
        #expect(moved.pageWidth == 595.28)
        #expect(moved.pageHeight == 841.89)
        #expect(moved.paperType == "A4")
        #expect(moved.marginLeft == 90)

        var custom = ScreenplayDocumentOptions()
        custom.pageWidth = 500
        custom.pageHeight = 700
        custom.paperType = "自定"
        #expect(custom.migratingDefaultLetterToA4() == custom)
    }

    @Test func theEpisodeWordCountCountsWritingNotSpacesOrPunctuation() {
        #expect(ManuscriptWordCount.count(in: "") == 0)
        #expect(ManuscriptWordCount.count(in: "女人笑了一下。") == 6)
        #expect(ManuscriptWordCount.count(in: "INT. 渡口 - 夜\n\n女人\n（对武士）\n刀不出鞘，伞不遮人。") == 1 + 2 + 1 + 2 + 3 + 8)
        #expect(ManuscriptWordCount.count(in: "He said: don't go, 2026!") == 5)
        #expect(ManuscriptWordCount.count(in: "她说OK，好的。") == 1 + 1 + 1 + 2)
    }

    private func same(_ lhs: NSColor, _ rhs: NSColor) -> Bool {
        abs(lhs.redComponent - rhs.redComponent) < 0.005
            && abs(lhs.greenComponent - rhs.greenComponent) < 0.005
            && abs(lhs.blueComponent - rhs.blueComponent) < 0.005
            && abs(lhs.alphaComponent - rhs.alphaComponent) < 0.005
    }
}
