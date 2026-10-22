import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct LibraryDocumentHistoryTests {
    @Test func recordsOriginalAndLatestAndSurvivesAWriterRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let writer = LibraryDocumentHistoryWriter(root: root)
        writer.record(sheetID: id, title: "正文", before: "原稿👨‍👩‍👧‍👦", text: "第一版")
        writer.record(sheetID: id, title: "正文", before: "第一版", text: "未落数据库的恢复稿")
        try await writer.drain()
        let beforeRestart = try await writer.versions(sheetID: id)
        #expect(beforeRestart.count == 3)
        let recovery = try #require(beforeRestart.first)
        #expect(try await writer.text(for: recovery) == "未落数据库的恢复稿")
        let restarted = LibraryDocumentHistoryWriter(root: root)
        restarted.record(sheetID: id, title: "正文", before: "第一版", text: "重新打开后编辑")
        try await restarted.drain()
        let retained = try await restarted.versions(sheetID: id)
        #expect(retained.contains { $0.id == recovery.id })
        #expect(try await restarted.text(for: recovery) == "未落数据库的恢复稿")
        let original = try #require(retained.first { $0.reason == "首次编辑前" })
        #expect(try await restarted.text(for: original) == "原稿👨‍👩‍👧‍👦")
    }

    @Test func compressedBlobsDeduplicateAndCorruptionDoesNotReturnText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let text = String(repeating: "春天\ne\u{301}👩🏽‍🚀\r\n", count: 500)
        let first = try LibraryDocumentHistoryIO.write(text: text, sheetID: id, title: "诗", reason: "手动", root: root, checkpoint: true)
        _ = try LibraryDocumentHistoryIO.write(text: text, sheetID: id, title: "诗", reason: "手动", root: root, checkpoint: true)
        let directory = LibraryDocumentHistoryIO.directory(id, root: root).appendingPathComponent("contents")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).count == 1)
        #expect(try LibraryDocumentHistoryIO.read(first, root: root).utf16.elementsEqual(text.utf16))
        try Data("broken".utf8).write(to: directory.appendingPathComponent(first.contentHash + ".lzfse"))
        #expect(throws: (any Error).self) { try LibraryDocumentHistoryIO.read(first, root: root) }
    }

    @Test func diskFailureIsReportedAndCannotMasqueradeAsFlushed() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("not a directory".utf8).write(to: root)
        let writer = LibraryDocumentHistoryWriter(root: root)
        writer.record(sheetID: UUID(), title: "正文", before: "旧", text: "新")
        await #expect(throws: (any Error).self) { try await writer.drain() }
        #expect(throws: (any Error).self) { try writer.flush() }
    }

    @Test func recoveryReplacementsDiscardOnlyUnreferencedIntermediateBlobs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let saved = try LibraryDocumentHistoryIO.write(text: "保留版本", sheetID: id, title: "文稿", reason: "自动", root: root, checkpoint: true)
        let intermediate = try LibraryDocumentHistoryIO.write(text: "中途恢复稿", sheetID: id, title: "文稿", reason: "自动", root: root, checkpoint: false)
        let latest = try LibraryDocumentHistoryIO.write(text: "最新恢复稿", sheetID: id, title: "文稿", reason: "自动", root: root, checkpoint: false)
        #expect(try LibraryDocumentHistoryIO.read(saved, root: root) == "保留版本")
        #expect(try LibraryDocumentHistoryIO.read(latest, root: root) == "最新恢复稿")
        let oldBlob = LibraryDocumentHistoryIO.directory(id, root: root).appendingPathComponent("contents/" + intermediate.contentHash + ".lzfse")
        #expect(!FileManager.default.fileExists(atPath: oldBlob.path))
    }

    @Test func continuousSaveSchedulingHasAMaximumDeadline() async throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        context.autosaveEnabled = false
        let sheet = LibrarySheet(text: "原稿")
        context.insert(sheet)
        try context.save()
        let model = LibraryWorkspaceModel()
        model.maximumSaveDelay = .milliseconds(60)
        for index in 0..<8 {
            sheet.text = "连续输入\(index)"
            model.scheduleSave(context, after: .seconds(15))
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!context.hasChanges, "Repeated debounce resets must not postpone durable saving indefinitely.")
        #expect(sheet.text == "连续输入7")
    }

    @Test func backupValueCaptureDoesNotFollowLaterModelOrAttachmentEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try LibraryStore.makeContainer(inMemory: true)
        let sheet = LibrarySheet(text: "捕获时正文")
        container.mainContext.insert(sheet)
        let attachment = LibraryAttachment(kind: .file, fileName: "a.txt", typeIdentifier: "public.text", data: Data("原附件".utf8))
        container.mainContext.insert(attachment); attachment.sheet = sheet
        let captured = try WorkspaceBackupSnapshot.captureValues(container.mainContext)
        sheet.text = "稍后正文"; attachment.data = Data("新附件".utf8)
        let stage = try await Task.detached {
            try WorkspaceBackupArchive.stage(captured, dataRoot: root.appendingPathComponent("data"), stagingRoot: root)
        }.value
        #expect(try WorkspaceBackupArchive.readSnapshot(stage).sheets.first?.text == "捕获时正文")
        #expect(try Data(contentsOf: stage.appendingPathComponent("Attachments/" + attachment.id.uuidString + ".bin")) == Data("原附件".utf8))
        _ = try WorkspaceBackupArchive.seal(stage)
        _ = try WorkspaceBackupArchive.verify(stage)
    }
}
