import AppKit
import Foundation
import PDFKit

/// 把当前这一页排成一份可阅读的 PDF：人设、大纲，或正在看的那一集正文。
enum ManuscriptExport {
    struct File {
        var name: String
        var data: Data
        var watermark: String
    }

    static func charactersFile(projectTitle: String, characters: [CanonCharacter]) -> File {
        document(projectTitle, part: "人设", body: charactersBody(characters))
    }

    static func outlineFile(projectTitle: String, markdown: String) -> File {
        document(projectTitle, part: "大纲", body: markdownBody(markdown, lead: "全剧总纲。第1集标题之前是故事梗概。"))
    }

    static func episodeFile(project: StoryProject, episode: StoryEpisode, names: Set<String>) -> File {
        document(project.title, part: "第\(episode.ordinal)集", body: episodeBody(episode, project: project, names: names))
    }

    static func episodeSliceFile(projectTitle: String, episode: EpisodeSlice, names: Set<String>) -> File {
        let body = NSMutableAttributedString()
        let canonical = "第\(episode.ordinal)集"
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = title.isEmpty || title == canonical || title == "第 \(episode.ordinal) 集"
            ? canonical : (title.hasPrefix(canonical) ? title : canonical + " · " + title)
        body.append(block(heading, .h1))
        body.append(block("状态：" + episode.status, .note))
        if episode.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body.append(block("这一集还没有正文。", .note))
        } else {
            body.append(fountainBody(FountainParser.finalDraftEditorText(episode.text), names: names))
        }
        return document(projectTitle, part: "04-第" + String(format: "%03d", episode.ordinal) + "集", body: body)
    }

    /// One episode inside the combined manuscript. Status is shown to the reader; empty text stays empty.
    struct EpisodeSlice {
        var ordinal: Int
        var title: String
        var status: String
        var text: String
    }

    /// Characters, outline, and the first five episodes in one PDF. Existing per-page exports stay separate.
    static func bundleFile(projectTitle: String, characters: [CanonCharacter], outline: String, episodes: [EpisodeSlice], names: Set<String>) -> File {
        let body = NSMutableAttributedString()
        body.append(block("人设、大纲与前5集正文合在这一份里。每一集标明已采用、候选未采用，或还没有正文。", .note))
        body.append(block("人设", .h1))
        body.append(charactersBody(characters, lead: "这一份里的人物来自当前可写的人设。若与已锁原文不同，锁定前不算数。一人一条身份 ID，穿越者与原身写在同一条里。"))
        body.append(block("大纲", .h1))
        body.append(markdownBody(outline, lead: "全剧总纲。若与已锁原文不同，这一份用的是尚未锁定的草稿。"))
        body.append(block("前5集正文", .h1))
        for episode in episodes.sorted(by: { $0.ordinal < $1.ordinal }) {
            let heading = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = heading.isEmpty ? "第\(episode.ordinal)集" : heading
            body.append(block("\(title)　状态：\(episode.status)", .h2))
            let trimmed = episode.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                body.append(block("这一集还没有正文。", .note))
            } else {
                body.append(fountainBody(trimmed, names: names))
            }
        }
        return document(projectTitle, part: "前5集合订", body: body)
    }

    static func plainFile(projectTitle: String, part: String, markdown: String, lead: String) -> File {
        document(projectTitle, part: part, body: markdownBody(markdown, lead: lead))
    }

    static func characterNames(store: LockedBundleStore) -> Set<String> {
        guard let characters = try? CanonRegistryStore.build(store).characters else { return [] }
        return Set(characters.flatMap { [$0.name] + $0.aliases })
    }

    private static func document(_ projectTitle: String, part: String, body: NSAttributedString) -> File {
        let title = projectTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let kicker = title.isEmpty ? ProductIdentity.displayName : title
        let watermark = "\(kicker) · \(ProductIdentity.displayName)"
        let exportID = UUID()
        let rendered = render(kicker: kicker, document: part, body: body, watermark: watermark)
        return File(name: filename(kicker, part), data: stamp(rendered, exportID: exportID), watermark: watermark)
    }

    /// Puts the export id in document info. This is not a hidden guarantee; the visible watermark is the page text.
    private static func stamp(_ data: Data, exportID: UUID) -> Data {
        guard let document = PDFDocument(data: data) else { return data }
        var attributes = document.documentAttributes ?? [:]
        attributes[PDFDocumentAttribute.creatorAttribute] = ProductIdentity.displayName
        attributes[PDFDocumentAttribute.keywordsAttribute] = ["\(ProductIdentity.displayName)导出", exportID.uuidString]
        attributes[PDFDocumentAttribute.subjectAttribute] = "可见水印不保证无法去除"
        document.documentAttributes = attributes
        return document.dataRepresentation() ?? data
    }

    static func write(_ file: File, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        try file.data.write(to: url, options: .atomic)
    }

    static func write(_ files: [File], to directory: URL) throws -> [URL] {
        let scoped = directory.startAccessingSecurityScopedResource()
        defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
        return try files.map { file in
            let url = directory.appendingPathComponent(file.name)
            try file.data.write(to: url, options: .atomic)
            ExportLedger.append(fileName: file.name, data: file.data, watermark: file.watermark)
            return url
        }
    }

    /// 让作者选一个文件夹。面板默认打开桌面；沙盒只有在作者选定之后才能写入。
    @MainActor
    static func promptAndWrite(_ file: File) throws -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导出到这里"
        panel.message = "将把「\(file.name)」写入所选文件夹。PDF 页面上有可见水印，不保证无法去除。"
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let folder = panel.url else { return nil }
        return try write([file], to: folder).first
    }

    static func filename(_ title: String, _ part: String) -> String {
        let cleaned = title.replacingOccurrences(of: #"[\\/:*?"<>|]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(cleaned.isEmpty ? ProductIdentity.displayName : cleaned)-\(part).pdf"
    }

    private static func charactersBody(_ characters: [CanonCharacter], lead: String = "已锁定的人物。一人一条身份 ID，穿越者与原身写在同一条里。") -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(block(lead, .note))
        if characters.isEmpty {
            result.append(block("还没有可导出的人物。", .body))
            return result
        }
        for character in characters {
            result.append(block(character.name, .h1))
            if !character.aliases.isEmpty {
                result.append(block("同一人：" + character.aliases.joined(separator: "、"), .note))
            }
            result.append(block("身份 ID  " + character.id.uuidString, .note))
            let rows = ReviewText.characterRows(in: character.profile)
            if rows.main.isEmpty {
                let plain = ReviewText.plain(character.profile)
                if !plain.isEmpty { result.append(block(plain, .body)) }
            } else {
                for row in rows.main { result.append(labeled(row.label, row.value)) }
            }
            for row in rows.sources {
                result.append(labeled(row.label, row.value, quiet: true))
            }
        }
        return result
    }

    private static func markdownBody(_ source: String, lead: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(block(lead, .note))
        for raw in source.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.range(of: #"^#{1,6}\s+"#, options: .regularExpression) != nil {
                let level = trimmed.prefix(while: { $0 == "#" }).count
                let title = ReviewText.plain(trimmed)
                if !title.isEmpty { result.append(block(title, level <= 1 ? .h1 : .h2)) }
                continue
            }
            let line = ReviewText.plain(trimmed)
            if !line.isEmpty { result.append(block(line, .body)) }
        }
        if result.length == 0 { result.append(block("大纲是空的。", .body)) }
        return result
    }

    private static func episodeBody(_ episode: StoryEpisode, project: StoryProject, names: Set<String>) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(block(episodeHeading(episode), .h1))
        let trimmed = episodeText(episode, project: project).trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            result.append(block("这一集还没有正文。", .note))
            return result
        }
        result.append(fountainBody(trimmed, names: names))
        return result
    }

    private static func fountainBody(_ trimmed: String, names: Set<String>) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for paragraph in FountainParser.paragraphs(in: trimmed, knownCharacterNames: names) {
            let line = paragraph.trimmedText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            switch paragraph.inferredType {
            case .sceneHeading, .section: result.append(block(line, .scene))
            case .character: result.append(block(line, .cue))
            case .parenthetical: result.append(block(line, .note))
            case .dialogue, .dualDialogue: result.append(block(line, .dialogue))
            case .transition: result.append(block(line, .note))
            default: result.append(block(line, .body))
            }
        }
        return result
    }

    private static func episodeHeading(_ episode: StoryEpisode) -> String {
        let ordinal = episode.ordinal
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonical = "第\(ordinal)集"
        let spaced = "第 \(ordinal) 集"
        if title.isEmpty || title == canonical || title == spaced { return canonical }
        if title.hasPrefix(spaced) { return canonical + title.dropFirst(spaced.count) }
        if title.hasPrefix(canonical) { return title }
        return "\(canonical)  \(title)"
    }

    private static func episodeText(_ episode: StoryEpisode, project: StoryProject) -> String {
        if project.currentEpisode?.id == episode.id {
            let live = project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !live.isEmpty { return FountainParser.finalDraftEditorText(project.screenplayText) }
        }
        return FountainParser.finalDraftEditorText(episode.bodyText)
    }

    private enum Kind { case h1, h2, scene, body, dialogue, cue, note }

    private static func labeled(_ label: String, _ value: String, quiet: Bool = false) -> NSAttributedString {
        let result = NSMutableAttributedString()
        result.append(block(label, quiet ? .note : .h2))
        result.append(block(value, .body))
        return result
    }

    private static func block(_ text: String, _ kind: Kind) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        var size: CGFloat = 11.5
        var weight: NSFont.Weight = .regular
        var color = NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1)
        var before: CGFloat = 2
        var after: CGFloat = 6
        switch kind {
        case .h1:
            size = 18; weight = .semibold; before = 18; after = 8
        case .h2:
            size = 12; weight = .semibold; before = 10; after = 2; color = NSColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1)
        case .scene:
            size = 12.5; weight = .semibold; before = 14; after = 6
        case .cue:
            size = 11.5; weight = .semibold; before = 10; after = 1; paragraph.alignment = .center
        case .dialogue:
            size = 11.5; before = 0; after = 8
            paragraph.firstLineHeadIndent = 36
            paragraph.headIndent = 36
        case .note:
            size = 10; before = 1; after = 4; color = NSColor(srgbRed: 0.35, green: 0.35, blue: 0.35, alpha: 1)
        case .body:
            break
        }
        paragraph.paragraphSpacingBefore = before
        paragraph.paragraphSpacing = after
        paragraph.lineSpacing = kind == .h1 || kind == .h2 ? 2 : 3.5
        let font = NSFont(name: weight == .semibold ? "PingFangSC-Semibold" : "PingFangSC-Regular", size: size)
            ?? NSFont.systemFont(ofSize: size, weight: weight)
        return NSAttributedString(string: text + "\n", attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }

    private static func render(kicker: String, document: String, body: NSAttributedString, watermark: String) -> Data {
        let pageWidth: CGFloat = 595.28
        let pageHeight: CGFloat = 841.89
        var media = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { return Data() }
        let margin: CGFloat = 54
        let textRect = CGRect(x: margin, y: margin, width: pageWidth - margin * 2, height: pageHeight - margin - 64)
        let framesetter = CTFramesetterCreateWithAttributedString(body)
        let total = body.length
        var location = 0
        var page = 1
        repeat {
            context.beginPDFPage(nil)
            drawFurniture(kicker: kicker, document: document, page: page, pageWidth: pageWidth, pageHeight: pageHeight, margin: margin, in: context)
            if location < total {
                let path = CGPath(rect: textRect, transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
                CTFrameDraw(frame, context)
                let visible = CTFrameGetVisibleStringRange(frame)
                location += max(visible.length, 1)
                if visible.length == 0 { context.endPDFPage(); context.closePDF(); return Data() }
            }
            drawWatermark(watermark, pageWidth: pageWidth, pageHeight: pageHeight, in: context)
            drawDisclaimer(margin: margin, in: context)
            context.endPDFPage()
            page += 1
        } while location < total
        context.closePDF()
        return data as Data
    }

    private static func drawFurniture(kicker: String, document: String, page: Int, pageWidth: CGFloat, pageHeight: CGFloat, margin: CGFloat, in context: CGContext) {
        let font = NSFont(name: "PingFangSC-Regular", size: 9) ?? NSFont.systemFont(ofSize: 9)
        let color = NSColor(srgbRed: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        let header = NSAttributedString(string: "\(kicker)  ·  \(document)", attributes: [.font: font, .foregroundColor: color])
        let number = NSAttributedString(string: "\(page)", attributes: [.font: font, .foregroundColor: color])
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: margin, y: pageHeight - 38)
        CTLineDraw(CTLineCreateWithAttributedString(header), context)
        let numberLine = CTLineCreateWithAttributedString(number)
        let numberWidth = CGFloat(CTLineGetTypographicBounds(numberLine, nil, nil, nil))
        context.textPosition = CGPoint(x: pageWidth - margin - numberWidth, y: pageHeight - 38)
        CTLineDraw(numberLine, context)
        context.restoreGState()
        context.setStrokeColor(CGColor(gray: 0.78, alpha: 1))
        context.setLineWidth(0.4)
        context.move(to: CGPoint(x: margin, y: pageHeight - 46))
        context.addLine(to: CGPoint(x: pageWidth - margin, y: pageHeight - 46))
        context.strokePath()
    }

    private static func drawWatermark(_ text: String, pageWidth: CGFloat, pageHeight: CGFloat, in context: CGContext) {
        let font = NSFont.systemFont(ofSize: 42, weight: .semibold)
        let color = NSColor.black.withAlphaComponent(0.12)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
        context.saveGState()
        context.translateBy(x: pageWidth / 2, y: pageHeight / 2)
        context.rotate(by: -35 * .pi / 180)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -width / 2, y: 0)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private static func drawDisclaimer(margin: CGFloat, in context: CGContext) {
        let font = NSFont.systemFont(ofSize: 8)
        let color = NSColor(srgbRed: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "可见水印嵌在页面中，不保证无法去除",
            attributes: [.font: font, .foregroundColor: color]
        ))
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: margin, y: 28)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
