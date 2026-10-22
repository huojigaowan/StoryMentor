import Foundation

/// A portable directory of ordinary Markdown files and original attachment bytes.
/// Link rewriting happens only in the export snapshot, never in the live editor.
nonisolated enum LibraryMarkdownPackage {
    struct Source: Equatable, Sendable {
        let id: UUID
        let title: String
        let text: String
        let projectID: UUID?
        var aliases: [String] = []
        var path: [String] = []
        var ordinal: Int = 0
    }

    struct Attachment: Equatable, Sendable {
        let id: UUID
        let fileName: String
        let data: Data
    }

    struct Manifest: Codable, Sendable {
        let schemaVersion: Int
        let title: String
        let documents: [DocumentRecord]
        let attachments: [AttachmentRecord]
    }
    struct DocumentRecord: Codable, Sendable {
        let id: UUID
        let title: String
        let file: String
        let projectID: UUID?
        let sourcePath: [String]
        let sourceHash: String
        let exportedHash: String
        let aliases: [String]
    }
    struct AttachmentRecord: Codable, Sendable {
        let id: UUID
        let file: String
        let originalName: String
    }

    static func fileName(for source: Source, index: Int) -> String {
        String(format: "%04d", index + 1) + " " + safeName(source.title.isEmpty ? "未命名文稿" : source.title) + ".md"
    }

    static func directoryName(for title: String) -> String {
        safeName(title.isEmpty ? "未命名" : title) + " Markdown"
    }

    static func wrapper(_ document: LibraryExport.Document) throws -> FileWrapper {
        let sources: [Source]
        if document.portableSources.isEmpty {
            sources = document.sheets.enumerated().map { index, text in
                Source(id: deterministicID(index: index, text: text), title: MarkdownXL.title(of: text), text: text, projectID: nil)
            }
        } else { sources = document.portableSources }
        let names = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ($0.element.id, fileName(for: $0.element, index: $0.offset)) })
        let attachments = Dictionary(document.portableAttachments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let assetNames = attachments.mapValues { $0.id.uuidString.lowercased() + "-" + safeName($0.fileName) }
        var files: [String: FileWrapper] = [:]
        var records: [DocumentRecord] = []
        for source in sources {
            let text = try rewrite(source, among: sources, fileNames: names, attachmentNames: assetNames)
            guard let name = names[source.id] else { continue }
            files[name] = FileWrapper(regularFileWithContents: Data(text.utf8))
            records.append(DocumentRecord(id: source.id, title: source.title, file: "Documents/" + name,
                projectID: source.projectID, sourcePath: source.path, sourceHash: LockedBundleStore.hash(source.text),
                exportedHash: LockedBundleStore.hash(text), aliases: source.aliases))
        }
        var assetFiles: [String: FileWrapper] = [:]
        var assetRecords: [AttachmentRecord] = []
        for attachment in attachments.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard let name = assetNames[attachment.id] else { continue }
            assetFiles[name] = FileWrapper(regularFileWithContents: attachment.data)
            assetRecords.append(AttachmentRecord(id: attachment.id, file: "Attachments/" + name, originalName: attachment.fileName))
        }
        let manifest = Manifest(schemaVersion: 1, title: document.title, documents: records, attachments: assetRecords)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return FileWrapper(directoryWithFileWrappers: [
            "Documents": FileWrapper(directoryWithFileWrappers: files),
            "Attachments": FileWrapper(directoryWithFileWrappers: assetFiles),
            "manifest.json": FileWrapper(regularFileWithContents: try encoder.encode(manifest)),
        ])
    }

    static func attachmentIDs(in text: String) -> Set<UUID> {
        guard let pattern = try? NSRegularExpression(pattern: "attachment:([0-9A-Fa-f-]{36})") else { return [] }
        let source = text as NSString
        return Set(pattern.matches(in: text, range: NSRange(location: 0, length: source.length)).compactMap {
            UUID(uuidString: source.substring(with: $0.range(at: 1)))
        })
    }

    private static func rewrite(_ source: Source, among sources: [Source], fileNames: [UUID: String],
                                attachmentNames: [UUID: String]) throws -> String {
        let text = source.text as NSString
        var replacements: [(NSRange, String)] = []
        for block in MarkdownXL.blocks(in: text) where block.kind.hasInlineMarks {
            let spans = MarkdownXL.inlineSpans(of: block, in: text)
            let excluded = spans.filter { $0.kind == .code || $0.kind == .comment }.map(\.range)
            for span in spans where span.kind == .link || span.kind == .image || span.kind == .wikiLink {
                guard !excluded.contains(where: { NSIntersectionRange($0, span.range).length > 0 }),
                      let raw = span.target else { continue }
                let destination = raw + (span.kind == .wikiLink ? (span.fragment.map { "#" + $0 } ?? "") : "")
                let label = LibraryTextObject.decodeInlineText(text.substring(with: span.contentRange))
                let newDestination: String?
                if let attachmentID = LibraryAttachment.id(in: destination) {
                    guard let name = attachmentNames[attachmentID] else {
                        throw WorkbenchError.message("附件 \(attachmentID.uuidString) 缺失，未写出不完整的 Markdown 文件夹。")
                    }
                    newDestination = "../Attachments/" + encodedPath(name)
                } else if span.kind == .wikiLink || UnifiedDocumentReference(url: destination)?.kind == .librarySheet {
                    let link = LibraryDocumentLink(destination)
                    if let target = resolve(link, from: source, among: sources), let name = fileNames[target.id] {
                        newDestination = encodedPath(name) + (link.anchor.map { "#" + encodedFragment($0) } ?? "")
                    } else { newDestination = nil }
                } else { newDestination = nil }
                if let newDestination {
                    let object = LibraryTextObject(kind: span.kind == .image ? .image : .link,
                                                   label: label, destination: newDestination)
                    replacements.append((span.range, object.markdown))
                }
            }
        }
        let result = NSMutableString(string: source.text)
        var boundary = text.length
        for (range, replacement) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            guard NSMaxRange(range) <= boundary else { continue }
            result.replaceCharacters(in: range, with: replacement)
            boundary = range.location
        }
        return result as String
    }

    private static func resolve(_ link: LibraryDocumentLink, from source: Source, among sources: [Source]) -> Source? {
        if let reference = link.reference { return sources.first { $0.id == reference.documentID } }
        if link.title.isEmpty { return source }
        let wanted = LibraryStore.normalizedTitle(link.title)
        let found = sources.filter {
            LibraryStore.normalizedTitle($0.title) == wanted || $0.aliases.contains { LibraryStore.normalizedTitle($0) == wanted }
                || LibraryStore.normalizedTitle(($0.path + [$0.title]).joined(separator: "/")) == wanted
        }
        let local = found.filter { $0.projectID == source.projectID }
        let candidates = local.isEmpty ? found : local
        // A portable export never silently chooses an ambiguous namesake.
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func safeName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:\0\n\r")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Filesystem limits count bytes, not characters. Leave room for the
        // sequence/UUID prefix and keep a usable attachment extension.
        let extensionName = (cleaned as NSString).pathExtension
        let suffix = !extensionName.isEmpty && extensionName.utf8.count <= 16 ? "." + extensionName : ""
        let stem = suffix.isEmpty ? cleaned : String(cleaned.dropLast(suffix.count))
        var shortened = ""
        var bytes = 0
        for character in stem {
            let fragment = String(character)
            guard bytes + fragment.utf8.count <= 180 - suffix.utf8.count else { break }
            shortened.append(character)
            bytes += fragment.utf8.count
        }
        shortened += suffix
        return shortened.isEmpty || shortened == "." || shortened == ".." ? "附件" : shortened
    }
    private static func encodedPath(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "#?%"))) ?? value
    }
    private static func encodedFragment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.subtracting(CharacterSet(charactersIn: "#%"))) ?? value
    }
    private static func deterministicID(index: Int, text: String) -> UUID {
        let hash = Array(LockedBundleStore.hash("\(index):" + text).prefix(32))
        let value = String(hash[0..<8]) + "-" + String(hash[8..<12]) + "-" + String(hash[12..<16]) + "-" + String(hash[16..<20]) + "-" + String(hash[20..<32])
        return UUID(uuidString: value)!
    }
}
