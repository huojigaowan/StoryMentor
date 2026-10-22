import AppKit

/// Screen and PDF use the same typography in page points; only the editor applies zoom.
enum ScreenplayElementTypography {
    static func attributes(
        for style: ScreenplayElementStyleDefinition,
        document: ScreenplayDocumentOptions,
        scale: CGFloat = 1
    ) -> [NSAttributedString.Key: Any] {
        let face = ScreenplayElementFontFace.resolve(style, size: CGFloat(style.fontSize) * scale)
        let paragraph = NSMutableParagraphStyle()
        let contentLeft = document.marginLeft / 72
        let contentRight = (document.pageWidth - document.marginRight) / 72
        var left = style.leftIndentInches
        var right = style.rightBoundaryInches
        if style.alignment == .center {
            // Match the editor: center the column within the document's body margins.
            let center = (contentLeft + contentRight) / 2
            let width = max(0.5, right - left)
            left = center - width / 2
            right = center + width / 2
        }
        paragraph.alignment = style.alignment.nsTextAlignment
        paragraph.headIndent = max(0, CGFloat(left - contentLeft) * 72 * scale)
        paragraph.firstLineHeadIndent = paragraph.headIndent
        paragraph.tailIndent = min(0, CGFloat(right - contentRight) * 72 * scale)
        paragraph.paragraphSpacingBefore = CGFloat(style.spacingBefore) * scale
        paragraph.paragraphSpacing = CGFloat(style.spacingAfter) * scale
        let spacing: Double = switch document.lineSpacing {
        case "Very Tight": 0.85
        case "Tight": 0.93
        case "Loose": 1.15
        default: 1
        }
        // Allow the font's actual line height, including CJK fallback glyphs.
        paragraph.lineHeightMultiple = CGFloat(max(style.lineSpacing, 0.8) * spacing)
        paragraph.lineBreakMode = .byWordWrapping
        var result: [NSAttributedString.Key: Any] = [
            .font: face.font,
            .paragraphStyle: paragraph
        ]
        if face.syntheticBold { result[.strokeWidth] = -2.4 }
        if let obliqueness = face.obliqueness { result[.obliqueness] = obliqueness }
        return result
    }
}
