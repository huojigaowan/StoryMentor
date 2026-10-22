import AppKit
import ImageIO

extension LibraryTextObject.Kind {
    /// Shown as one chip the caret steps over; the others stay text.
    var isAtomic: Bool { self == .image || self == .footnote }

    var editorTitle: String {
        switch self {
        case .link, .wikiLink: "链接"
        case .image: "图片"
        case .footnote: "脚注"
        case .table: "表格"
        }
    }
}

/// All interaction uses source offsets. Only the content-storage delegate
/// projects the objects, so saving, undo, search and split views keep Markdown.
/// Images and footnotes are chips; links stay words the caret moves through,
/// their addresses hidden; tables are grids (`LibraryTableEditing`).
extension LibraryTextView {
    static let objectPasteboardType = NSPasteboard.PasteboardType("com.storymentor.library.objects.v1")

    private struct Clipboard: Codable {
        var markdown: String
        var images: [String: Data]
    }

    func textObjects(in range: NSRange) -> [LibraryTextObject] {
        guard objectRenderer != nil, let storage = textStorage,
              range.location != NSNotFound, range.location <= storage.length else { return [] }
        return LibraryTextObject.objects(in: storage.mutableString, range: range,
                                         reading: { self.blocks(in: $0, wholeTables: true) })
    }

    func textObject(at location: Int, includingEnd: Bool = false) -> LibraryTextObject? {
        guard location >= 0 else { return nil }
        let start = includingEnd ? max(0, location - 1) : location
        let objects = textObjects(in: NSRange(location: start, length: includingEnd ? location - start + 1 : 0))
        return objects.first { NSLocationInRange(location, $0.range) }
            ?? (includingEnd ? objects.last { NSMaxRange($0.range) == location } : nil)
    }

    /// An image or footnote holding `location`: one chip the caret steps over.
    func atomicObject(at location: Int) -> LibraryTextObject? {
        guard location >= 0, let object = textObject(at: location), object.kind.isAtomic else { return nil }
        return object
    }

    /// `range`, grown so it holds whole chips and never ends inside a
    /// link's hidden address.
    func expandedObjectRange(_ range: NSRange) -> NSRange {
        guard range.location != NSNotFound, range.length > 0 else { return range }
        // Objects never overlap: only one holding an end of the range reaches
        // past it, so a long selection's lines in between are not read.
        var expanded = range
        for end in Set([range.location, NSMaxRange(range) - 1]) {
            for object in textObjects(in: NSRange(location: end, length: 1)) where object.kind.isAtomic {
                expanded = NSUnionRange(expanded, object.range)
            }
        }
        if let hidden = hiddenAddress(at: expanded.location), expanded.location > hidden.address.location {
            expanded = NSUnionRange(expanded, hidden.address)
        }
        if let hidden = hiddenAddress(at: NSMaxRange(expanded) - 1), NSMaxRange(expanded) < NSMaxRange(hidden.address) {
            expanded = NSUnionRange(expanded, hidden.address)
        }
        return expanded
    }

    /// The address a link, image or 双链 keeps out of sight — “(地址)”, or
    /// a 双链's “标题|” — when `location` is at its start or inside it, and
    /// the whole link. Typing there would write into what cannot be seen.
    func hiddenAddress(at location: Int) -> (address: NSRange, span: NSRange)? {
        guard objectRenderer != nil, let storage = textStorage, location >= 0, location < storage.length,
              let block = block(at: location), block.kind.hasInlineMarks, block.contentRange.length > 0,
              block.range.length < LibraryTextStyler.revealLimit else { return nil }
        let text: NSString = storage.mutableString
        guard text.range(of: "[", options: .literal, range: block.contentRange).location != NSNotFound else { return nil }
        for span in MarkdownXL.inlineSpans(of: block, in: text)
        where span.kind == .link || span.kind == .wikiLink || span.kind == .image {
            guard NSLocationInRange(location, span.range),
                  let address = LibraryTextStyler.addressParts(of: span).address, address.length > 0 else { continue }
            if NSLocationInRange(location, address) { return (address, span.range) }
        }
        return nil
    }

    /// The hidden address that ends at `location`, where the caret stands
    /// after it.
    func hiddenAddress(endingAt location: Int) -> (address: NSRange, span: NSRange)? {
        guard location > 0, let found = hiddenAddress(at: location - 1),
              NSMaxRange(found.address) == location else { return nil }
        return found
    }

    /// Where the caret may stand: never among characters the page does not
    /// show. It goes where it shows; when that is where it already was, a
    /// key moved it, and it goes on past them the way it moved.
    func objectSelection(_ range: NSRange, from old: NSRange) -> NSRange {
        guard !hasMarkedText(), !isReplacingObject, objectRenderer != nil,
              range.location != NSNotFound else { return range }
        if range.length > 0 { return expandedObjectRange(range) }
        let location = range.location
        let backward = old.length == 0 && location < old.location
        if let caret = tableCaret(location, from: old) { return NSRange(location: caret, length: 0) }
        if let object = atomicObject(at: location), location > object.range.location {
            // Everything after the chip's glyph draws at its right edge.
            let end = NSMaxRange(object.range)
            return NSRange(location: backward && old.location == end ? object.range.location : end, length: 0)
        }
        if let hidden = hiddenAddress(at: location) {
            let end = NSMaxRange(hidden.address)
            if backward, old.location == end { return NSRange(location: max(0, hidden.address.location - 1), length: 0) }
            return NSRange(location: end, length: 0)
        }
        return range
    }

    /// The object a click at `point` is on: a chip only where it is drawn;
    /// a link or table anywhere in its text.
    func textObject(at point: NSPoint) -> LibraryTextObject? {
        guard let window, let object = textObject(at: characterIndexForInsertion(at: point), includingEnd: true) else { return nil }
        guard object.kind.isAtomic else { return object }
        let screen = firstRect(forCharacterRange: NSRange(location: object.range.location, length: 1), actualRange: nil)
        let rect = convert(window.convertFromScreen(screen), from: nil)
        return rect.contains(point) ? object : nil
    }

    func deleteTextObject(backward: Bool) -> Bool {
        guard isEditable, !hasMarkedText(), objectRenderer != nil else { return false }
        let selection = selectedRange()
        if selection.length > 0 {
            let expanded = expandedObjectRange(selection)
            guard expanded != selection else { return false }
            replaceObjectCharacters(in: expanded, with: "", action: "删除对象")
            return true
        }
        if let object = atomicObject(at: backward ? selection.location - 1 : selection.location) {
            replaceObjectCharacters(in: object.range, with: "", action: "删除对象")
            return true
        }
        if backward, let hidden = hiddenAddress(endingAt: selection.location) {
            // The key would take apart an address out of sight: show the
            // whole link first; the next press deletes it.
            setSelectedRange(hidden.span)
            return true
        }
        return false
    }

    func replaceObjectCharacters(in range: NSRange, with text: String, action: String) {
        breakUndoCoalescing()
        isReplacingObject = true
        defer { isReplacingObject = false; breakUndoCoalescing() }
        insertText(text, replacementRange: range)
        undoManager?.setActionName(action)
    }

    @objc func editSelectedTextObject(_ sender: NSMenuItem) {
        let location = (sender.representedObject as? NSValue)?.rangeValue.location ?? selectedRange().location
        if let object = textObject(at: location, includingEnd: true) { onEditObject?(object) }
    }

    /// Ordinary paste outside the app gets readable text; the private payload
    /// preserves Markdown and image bytes for paste into another sheet.
    func copyTextObjects(to pasteboard: NSPasteboard) -> Bool {
        let text = string as NSString
        let selections = selectedRanges.map { expandedObjectRange($0.rangeValue) }.filter { $0.length > 0 }
        guard !selections.isEmpty else { return false }
        guard selections.allSatisfy({ $0.location != NSNotFound && NSMaxRange($0) <= text.length }) else { return false }
        // The rule between sheets is matched as written: quick on a long copy.
        let markdown = selections.map { text.substring(with: $0) }.joined(separator: "\n")
            .replacingOccurrences(of: LibraryTextEditor.separator, with: "\n\n", options: .literal)
        var images: [String: Data] = [:]
        var readableParts: [String] = []
        for range in selections {
            let objects = textObjects(in: range).filter { NSIntersectionRange($0.range, range) == $0.range }
            for object in objects where object.kind == .image && object.destination.hasPrefix("attachment:") {
                if let data = objectRenderer?.imageData(object.destination) { images[object.destination] = data }
            }
            let relative = objects.map { object in
                var copy = object
                copy.range.location -= range.location
                return copy
            }
            readableParts.append(Self.readableObjectText(text.substring(with: range), objects: relative))
        }
        guard let data = try? JSONEncoder().encode(Clipboard(markdown: markdown, images: images)) else { return false }
        pasteboard.declareTypes([Self.objectPasteboardType, .string], owner: nil)
        let readable = readableParts.joined(separator: "\n")
            .replacingOccurrences(of: LibraryTextEditor.separator, with: "\n\n", options: .literal)
        return pasteboard.setData(data, forType: Self.objectPasteboardType)
            && pasteboard.setString(readable, forType: .string)
    }

    static func readableObjectText(_ markdown: String) -> String {
        readableObjectText(markdown, objects: LibraryTextObject.objects(in: markdown as NSString))
    }

    private static func readableObjectText(_ markdown: String, objects: [LibraryTextObject]) -> String {
        let result = NSMutableString(string: markdown)
        for object in objects.reversed() {
            let replacement: String
            switch object.kind {
            case .link, .wikiLink: replacement = object.displayText
            case .image: replacement = "〔图片：\(object.displayText)〕"
            case .footnote: replacement = "〔脚注：\(object.label)〕"
            case .table: replacement = object.rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            }
            result.replaceCharacters(in: object.range, with: replacement)
        }
        return result as String
    }

    @objc func copyObjectMarkdown(_ sender: Any?) {
        let text = string as NSString
        let selected = selectedRanges.map { text.substring(with: expandedObjectRange($0.rangeValue)) }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(selected.replacingOccurrences(of: LibraryTextEditor.separator, with: "\n\n"), forType: .string)
    }

    func pasteTextObjects(from pasteboard: NSPasteboard) -> Bool {
        guard isEditable, let data = pasteboard.data(forType: Self.objectPasteboardType),
              let payload = try? JSONDecoder().decode(Clipboard.self, from: data) else { return false }
        var markdown = payload.markdown
        var importedAddresses: [String: String] = [:]
        // Import a fresh copy, so deleting the original sheet cannot orphan the
        // pasted image. Use the same import path as ordinary image paste.
        for (address, bytes) in payload.images {
            guard let image = NSImage(data: bytes), let onImport else { return false }
            let temporary = NSPasteboard.withUniqueName()
            defer { temporary.releaseGlobally() }
            if let source = CGImageSourceCreateWithData(bytes as CFData, nil),
               let identifier = CGImageSourceGetType(source) as String?,
               LibraryStore.imagePasteboardTypes.contains(NSPasteboard.PasteboardType(identifier)), identifier != "public.tiff" {
                temporary.setData(bytes, forType: NSPasteboard.PasteboardType(identifier))
            } else {
                guard let tiff = image.tiffRepresentation else { return false }
                temporary.setData(tiff, forType: .tiff)
            }
            guard let imported = onImport(temporary, selectedRange()),
                  let replacement = LibraryTextObject.objects(in: imported as NSString).first(where: { $0.kind == .image }) else { return false }
            importedAddresses[address] = replacement.destination
        }
        if !importedAddresses.isEmpty {
            let result = NSMutableString(string: markdown)
            for var object in LibraryTextObject.objects(in: markdown as NSString).reversed() where object.kind == .image {
                guard let imported = importedAddresses[object.destination] else { continue }
                object.destination = imported
                result.replaceCharacters(in: object.range, with: object.markdown)
            }
            markdown = result as String
        }
        replaceObjectCharacters(in: expandedObjectRange(selectedRange()), with: markdown, action: "粘贴")
        return true
    }
}
