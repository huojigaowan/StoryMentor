import AppKit
import Foundation
import SwiftData
import UniformTypeIdentifiers

/// 附件: images and files kept with a sheet. An inline image points at its
/// attachment as `![说明](attachment:ID)`, a file as `[名称](attachment:ID)`.
/// An address finds its attachment wherever it is kept, so a merged or split
/// sheet's images keep showing.
@MainActor
extension LibraryStore {
    /// Larger files are refused: the store keeps them, and every backup carries them.
    static let attachmentLimit = 200 * 1_024 * 1_024

    static func attachment(_ id: UUID, in context: ModelContext) -> LibraryAttachment? {
        let descriptor = FetchDescriptor<LibraryAttachment>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    /// The attachment an address points at, when it is one of ours.
    static func attachment(at address: String, in context: ModelContext) -> LibraryAttachment? {
        LibraryAttachment.id(in: address).flatMap { attachment($0, in: context) }
    }

    /// Keeps bytes with the sheet.
    @discardableResult
    static func attach(_ data: Data, fileName: String, typeIdentifier: String, to sheet: LibrarySheet,
                       in context: ModelContext) -> LibraryAttachment {
        let type = UTType(typeIdentifier)
        let kind: LibraryAttachmentKind = type?.conforms(to: .image) == true ? .image : .file
        let attachment = LibraryAttachment(kind: kind, fileName: fileName, typeIdentifier: typeIdentifier, data: data)
        context.insert(attachment)
        attachment.sheet = sheet
        sheet.touch()
        return attachment
    }

    enum AttachmentProblem: LocalizedError {
        case tooLarge(String)
        case unreadable(String)

        var errorDescription: String? {
            switch self {
            case .tooLarge(let name): "“\(name)”超过 200 MB，没有附加。"
            case .unreadable(let name): "“\(name)”读不出来，没有附加。"
            }
        }
    }

    /// A file from disk, copied in.
    @discardableResult
    static func attach(fileAt url: URL, to sheet: LibrarySheet, in context: ModelContext) throws -> LibraryAttachment {
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .contentTypeKey])
        if values?.isDirectory == true { throw AttachmentProblem.unreadable(name) }
        if let size = values?.fileSize, size > attachmentLimit { throw AttachmentProblem.tooLarge(name) }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { throw AttachmentProblem.unreadable(name) }
        guard data.count <= attachmentLimit else { throw AttachmentProblem.tooLarge(name) }
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension) ?? .data
        return attach(data, fileName: name, typeIdentifier: type.identifier, to: sheet, in: context)
    }

    /// The Markdown that shows an attachment: an image inline, a file as a link.
    static func markdown(for attachment: LibraryAttachment) -> String {
        switch attachment.kind {
        case .image: "![](\(attachment.reference))"
        case .file: "[\(escapedLabel(attachment.fileName))](\(attachment.reference))"
        }
    }

    private static func escapedLabel(_ label: String) -> String {
        label.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }

    /// The bytes behind an image address: an attachment, a `file://` URL or
    /// a path on this Mac. Addresses on the web are not fetched.
    static func imageData(at address: String, in context: ModelContext) -> Data? {
        if let attachment = attachment(at: address, in: context) {
            return attachment.kind == .image || UTType(attachment.typeIdentifier)?.conforms(to: .image) == true
                ? attachment.data : nil
        }
        let url: URL?
        if address.hasPrefix("file://") {
            url = URL(string: address)
        } else if address.hasPrefix("/") || address.hasPrefix("~") {
            url = URL(fileURLWithPath: (address as NSString).expandingTildeInPath)
        } else {
            url = nil
        }
        guard let url, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= attachmentLimit else { return nil }
        return try? Data(contentsOf: url)
    }

    /// An image for set text (阅读视图, exports), with a file name to write it under.
    static func richImage(at address: String, in context: ModelContext) -> LibraryRichImage? {
        guard let data = imageData(at: address, in: context) else { return nil }
        if let attachment = attachment(at: address, in: context) {
            return LibraryRichImage(data: data, fileName: attachment.fileName.isEmpty ? "image" : attachment.fileName)
        }
        let name = URL(string: address)?.lastPathComponent ?? (address as NSString).lastPathComponent
        return LibraryRichImage(data: data, fileName: name.isEmpty ? "image" : name)
    }

    /// Opens an attachment in the app that opens its kind, from a copy in
    /// the caches folder (the store's own bytes are never handed out).
    static func open(_ attachment: LibraryAttachment) throws {
        let url = try temporaryCopy(of: attachment)
        NSWorkspace.shared.open(url)
    }

    static func temporaryCopy(of attachment: LibraryAttachment) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "StoryMentorAttachments", directoryHint: .isDirectory)
            .appending(path: attachment.id.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = attachment.fileName.isEmpty ? "附件" : LibraryExport.fileName(attachment.fileName)
        let url = folder.appending(path: name)
        try attachment.data.write(to: url, options: .atomic)
        return url
    }

    /// Copies of a sheet's attachments for a copy of the sheet; the copy's
    /// text points at its own.
    static func copyAttachments(of source: LibrarySheet, to copy: LibrarySheet, in context: ModelContext) {
        var text = copy.text
        for attachment in source.attachments {
            let duplicate = LibraryAttachment(kind: attachment.kind, fileName: attachment.fileName,
                                              typeIdentifier: attachment.typeIdentifier, data: attachment.data,
                                              caption: attachment.caption)
            context.insert(duplicate)
            duplicate.sheet = copy
            text = text.replacingOccurrences(of: attachment.reference, with: duplicate.reference)
        }
        if text != copy.text { copy.setText(text) }
    }

    /// Attachments referred to in `text` move to `sheet` (分断, 合并).
    static func adoptAttachments(referencedIn text: String, by sheet: LibrarySheet, in context: ModelContext) {
        guard text.contains(LibraryAttachment.scheme) else { return }
        for span in MarkdownXL.inlineSpans(in: text) where span.kind == .image || span.kind == .link {
            guard let address = span.target, let found = attachment(at: address, in: context),
                  found.sheet?.id != sheet.id else { continue }
            found.sheet = sheet
        }
    }

    // MARK: Pasting and dropping

    static let imagePasteboardTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic"),
    ]

    /// What a paste or a drop brought: the Markdown for what was kept, and
    /// why anything was refused.
    struct ImportResult {
        var markdown: String?
        var problems: [String] = []
    }

    /// Files or a picture on the pasteboard, kept with `sheet`. A file that
    /// cannot be kept is told about; the others still come in.
    static func importItems(from pasteboard: NSPasteboard, to sheet: LibrarySheet,
                            in context: ModelContext) -> ImportResult {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            var result = ImportResult()
            var lines: [String] = []
            for url in urls {
                do {
                    lines.append(markdown(for: try attach(fileAt: url, to: sheet, in: context)))
                } catch {
                    result.problems.append(error.localizedDescription)
                }
            }
            result.markdown = lines.isEmpty ? nil : lines.joined(separator: "\n")
            return result
        }
        for type in imagePasteboardTypes {
            guard var data = pasteboard.data(forType: type) else { continue }
            var identifier = (UTType(type.rawValue) ?? .png).identifier
            if type == .tiff, let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                // TIFF from screenshots and other apps is large; PNG keeps every pixel.
                data = png
                identifier = UTType.png.identifier
            }
            guard data.count <= attachmentLimit else {
                return ImportResult(problems: [AttachmentProblem.tooLarge("粘贴的图片").localizedDescription])
            }
            let ext = UTType(identifier)?.preferredFilenameExtension ?? "png"
            let attachment = attach(data, fileName: "图片.\(ext)", typeIdentifier: identifier, to: sheet, in: context)
            return ImportResult(markdown: markdown(for: attachment))
        }
        return ImportResult()
    }
}
