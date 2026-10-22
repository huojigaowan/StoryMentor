import AppKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibraryObjectClipboardTests {
    /// Uses the real attachment importer and a private pasteboard. The source
    /// is deleted before pasting, so a reused source UUID cannot pass the test.
    @Test func pastedImagesGetIndependentAttachmentsAfterTheSourceSheetIsDeleted() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let inbox = LibraryStore.inbox(in: context)
        let sourceSheet = LibraryStore.createSheet(in: inbox, text: "", in: context)
        let targetSheet = LibraryStore.createSheet(in: inbox, text: "", in: context)
        let png = try picture()
        let original = LibraryStore.attach(png, fileName: "中文照片.png", typeIdentifier: "public.png",
                                           to: sourceSheet, in: context)
        let originalID = original.id
        let originalAddress = original.reference
        let markdown = LibraryTextObject(kind: .image, label: "中文说明😀", destination: originalAddress).markdown
        let source = ClipboardEditorHarness(markdown + "\n" + markdown, sheetID: sourceSheet.id,
                                             attachments: .init(imageData: { LibraryStore.imageData(at: $0, in: context) },
                                                                importItems: { _, _ in nil }, linkToSheet: { _ in nil }))
        var importCount = 0
        let target = ClipboardEditorHarness("", sheetID: targetSheet.id,
                                            attachments: .init(imageData: { LibraryStore.imageData(at: $0, in: context) },
                                                               importItems: { board, sheetID in
            #expect(sheetID == targetSheet.id)
            importCount += 1
            return LibraryStore.importItems(from: board, to: targetSheet, in: context).markdown
        }, linkToSheet: { _ in nil }))
        defer { target.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        source.view.setSelectedRange(NSRange(location: 0, length: (source.view.string as NSString).length))
        #expect(source.view.copyTextObjects(to: board))
        #expect(board.data(forType: LibraryTextView.objectPasteboardType) != nil)
        source.close()
        context.delete(sourceSheet)
        try context.save()
        #expect(LibraryStore.attachment(originalID, in: context) == nil)

        target.perform { #expect(target.view.pasteTextObjects(from: board)) }
        let pasted = LibraryTextObject.objects(in: target.view.string).filter { $0.kind == .image }
        #expect(pasted.count == 2)
        #expect(pasted.map(\.label) == ["中文说明😀", "中文说明😀"])
        let address = try #require(pasted.first?.destination)
        #expect(address != originalAddress)
        #expect(pasted.allSatisfy { $0.destination == address })
        #expect(importCount == 1)
        let independent = try #require(LibraryStore.attachment(at: address, in: context))
        #expect(independent.id != originalID)
        #expect(independent.sheet?.id == targetSheet.id)
        #expect(independent.data == png)
        let decoded = try #require(NSBitmapImageRep(data: independent.data))
        let originalBitmap = try #require(NSBitmapImageRep(data: png))
        #expect(decoded.pixelsWide == 8)
        #expect(decoded.pixelsHigh == 6)
        // Compare the encoded source in the same color space. A deviceRGB
        // fixture's pre-encoding constants are not its decoded sRGB values.
        let pixel = try #require(decoded.colorAt(x: 3, y: 2)?.usingColorSpace(.sRGB))
        let originalPixel = try #require(originalBitmap.colorAt(x: 3, y: 2)?.usingColorSpace(.sRGB))
        #expect(abs(pixel.redComponent - originalPixel.redComponent) < 0.005)
        #expect(abs(pixel.greenComponent - originalPixel.greenComponent) < 0.005)
        #expect(abs(pixel.blueComponent - originalPixel.blueComponent) < 0.005)

        let result = target.view.string
        target.undo.undo()
        #expect(target.view.string.isEmpty)
        target.undo.redo()
        #expect(target.view.string == result)
        #expect(LibraryStore.imageData(at: address, in: context) != nil)
        #expect(LibraryStore.imageData(at: originalAddress, in: context) == nil)
        withExtendedLifetime(container) {}
    }

    @Test func imageImportRewritesOnlyImageDestinationsAndKeepsOtherCopiedText() throws {
        let oldAddress = "attachment:" + UUID().uuidString
        let newAddress = "attachment:" + UUID().uuidString
        let png = try picture()
        let unchanged = "原地址 \(oldAddress)\n`\(oldAddress)`\n[^备忘 \(oldAddress)]\n[附件说明](\(oldAddress))"
        let markdown = "![中文照片](\(oldAddress))\n" + unchanged
        let source = ClipboardEditorHarness(markdown, attachments: .init(imageData: { $0 == oldAddress ? png : nil },
                                                                        importItems: { _, _ in nil }, linkToSheet: { _ in nil }))
        let target = ClipboardEditorHarness("", attachments: .init(imageData: { _ in nil }, importItems: { board, _ in
            #expect(board.data(forType: .tiff) != nil || board.data(forType: .png) != nil)
            return "![](\(newAddress))"
        }, linkToSheet: { _ in nil }))
        defer { source.close(); target.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        source.view.setSelectedRange(NSRange(location: 0, length: (markdown as NSString).length))
        #expect(source.view.copyTextObjects(to: board))
        target.perform { #expect(target.view.pasteTextObjects(from: board)) }
        #expect(target.view.string == "![中文照片](\(newAddress))\n" + unchanged)
    }

    @Test func missingImageImporterCannotSilentlyPasteAnOriginalAttachmentReference() throws {
        let oldAddress = "attachment:" + UUID().uuidString
        let png = try picture()
        let source = ClipboardEditorHarness("![照片](\(oldAddress))",
                                            attachments: .init(imageData: { _ in png }, importItems: { _, _ in nil },
                                                               linkToSheet: { _ in nil }))
        let target = ClipboardEditorHarness("原正文")
        defer { source.close(); target.close() }
        target.view.onImport = nil
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        source.view.setSelectedRange(NSRange(location: 0, length: (source.view.string as NSString).length))
        #expect(source.view.copyTextObjects(to: board))
        #expect(!target.view.pasteTextObjects(from: board))
        #expect(target.view.string == "原正文")
        #expect(!target.undo.canUndo)
    }

    private func picture() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 6,
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB,
                                                   bytesPerRow: 0, bitsPerPixel: 0))
        let color = NSColor(deviceRed: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        for y in 0..<6 { for x in 0..<8 { bitmap.setColor(color, atX: x, y: y) } }
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}

@MainActor
private final class ClipboardEditorHarness {
    let view: LibraryTextView
    let coordinator: LibraryTextEditor.Coordinator
    let undo: UndoManager

    init(_ text: String, sheetID: UUID = UUID(), attachments: LibraryAttachmentSource = .none) {
        let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
                                     lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let editor = LibraryTextEditor(segments: [.init(sheetID: sheetID, text: text)], style: style, isEditable: true,
                                      session: LibraryEditorSession(), sync: LibraryEditorSync(), attachments: attachments,
                                      linkTitles: { _ in [] }, onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
        coordinator = LibraryTextEditor.Coordinator(editor)
        view = LibraryTextView.make()
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.string = text
        coordinator.attach(view)
        undo = coordinator.undoManager(for: view)!
        undo.groupsByEvent = false
        undo.removeAllActions()
    }

    func perform(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    func close() { coordinator.close() }
}
