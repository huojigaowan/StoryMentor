import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibraryMarkdownPackageTests {
    @Test func folderKeepsSeparateChaptersOriginalFilesAndPortableRelativeLinks() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let project = LibraryStore.createProject(title: "书", in: context)
        let person = LibraryStore.createSheet(in: project, text: "# 人物\n\n## 过去\n旧事。", in: context)
        let chapter = LibraryStore.createSheet(in: project, text: "# 开场\n", in: context)
        let bytes = Data([0, 1, 2, 3, 255])
        let attachment = LibraryAttachment(kind: .file, fileName: "档案 (原件).bin", typeIdentifier: "public.data", data: bytes)
        context.insert(attachment)
        attachment.sheet = chapter
        chapter.setText("# 开场\n\n[[人物#过去|回忆]]\n[档案](\(attachment.reference))\n"
                        + LibraryDocumentLink.markdown(for: person.id, title: "固定人物")
                        + "\n`[代码](\(attachment.reference))`\n")
        let sourceBeforeExport = chapter.text
        let document = try #require(LibraryExport.document(for: .group(project.id), in: context, includingPortableAttachments: true))
        let folder = try LibraryExport.fileWrapper(document, format: .markdownFolder, options: .init(style: .swissKnife))
        let manifestData = try #require(folder.fileWrappers?["manifest.json"]?.regularFileContents)
        let manifest = try JSONDecoder().decode(LibraryMarkdownPackage.Manifest.self, from: manifestData)
        #expect(manifest.documents.count == 2)
        #expect(manifest.attachments.count == 1)
        let chapterRecord = try #require(manifest.documents.first { $0.id == chapter.id })
        let personRecord = try #require(manifest.documents.first { $0.id == person.id })
        let chapterName = (chapterRecord.file as NSString).lastPathComponent
        let textData = try #require(folder.fileWrappers?["Documents"]?.fileWrappers?[chapterName]?.regularFileContents)
        let exported = try #require(String(data: textData, encoding: .utf8))
        #expect(exported.contains("[回忆]("))
        #expect(exported.contains("../Attachments/"))
        #expect(exported.contains((personRecord.file as NSString).lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!))
        #expect(exported.contains("`[代码](\(attachment.reference))`"))
        #expect(!exported.contains("storymentor://"))
        let assetName = (manifest.attachments[0].file as NSString).lastPathComponent
        #expect(folder.fileWrappers?["Attachments"]?.fileWrappers?[assetName]?.regularFileContents == bytes)
        #expect(manifest.documents.first { $0.id == chapter.id }?.sourceHash == LockedBundleStore.hash(sourceBeforeExport))
        #expect(chapter.text == sourceBeforeExport)
    }

    @Test func missingAttachmentFailsInsteadOfWritingAnIncompletePackage() throws {
        let missing = UUID()
        let document = LibraryExport.Document(title: "遗失附件", sheets: ["[原件](attachment:\(missing.uuidString))"])
        #expect(throws: WorkbenchError.self) { try LibraryMarkdownPackage.wrapper(document) }
    }

    @Test func duplicateTitlesAndHostileNamesCannotOverwriteOrEscapeTheFolder() throws {
        let project = UUID(), first = UUID(), second = UUID(), third = UUID(), asset = UUID()
        let sources = [
            LibraryMarkdownPackage.Source(id: first, title: "同名", text: "# 同名\n甲", projectID: project),
            LibraryMarkdownPackage.Source(id: second, title: "同名", text: "# 同名\n乙", projectID: project),
            LibraryMarkdownPackage.Source(id: third, title: "../../外面", text: "[[同名]]\n[文件](attachment:\(asset.uuidString))", projectID: project),
        ]
        let document = LibraryExport.Document(title: "测试", sheets: sources.map(\.text), portableSources: sources,
            portableAttachments: [.init(id: asset, fileName: "../../evil.bin", data: Data([42]))])
        let folder = try LibraryMarkdownPackage.wrapper(document)
        let files = try #require(folder.fileWrappers?["Documents"]?.fileWrappers)
        #expect(files.count == 3)
        #expect(files.keys.allSatisfy { !$0.contains("/") && !$0.contains("\\") })
        let thirdName = LibraryMarkdownPackage.fileName(for: sources[2], index: 2)
        let exported = try #require(files[thirdName]?.regularFileContents.flatMap { String(data: $0, encoding: .utf8) })
        #expect(exported.contains("[[同名]]"), "An ambiguous link must not be assigned to an arbitrary namesake.")
        #expect(folder.fileWrappers?["Attachments"]?.fileWrappers?.keys.allSatisfy { !$0.contains("/") } == true)
    }

    @Test func exportedFolderCanBeWrittenAndReadWithoutTheApplication() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let document = LibraryExport.Document(title: "诗集", sheets: ["# 雨\n一行\n\n二行\n"])
        try LibraryExport.write(document, format: .markdownFolder, options: .init(style: .swissKnife), to: root)
        let manifest = try JSONDecoder().decode(LibraryMarkdownPackage.Manifest.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
        let record = try #require(manifest.documents.first)
        let plainMarkdown = try String(contentsOf: root.appendingPathComponent(record.file), encoding: .utf8)
        #expect(plainMarkdown == document.sheets[0])
    }

    @Test func longChineseAndEmojiNamesRemainWritableAndKeepAttachmentExtension() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let asset = UUID()
        let name = String(repeating: "中文👩🏽‍💻", count: 100)
        let text = "# " + name + "\n[原件](attachment:\(asset.uuidString))"
        let document = LibraryExport.Document(title: "长文件名", sheets: [text],
            portableAttachments: [.init(id: asset, fileName: name + ".png", data: Data([1, 2, 3]))])
        try LibraryExport.write(document, format: .markdownFolder, options: .init(style: .swissKnife), to: root)
        let manifest = try JSONDecoder().decode(LibraryMarkdownPackage.Manifest.self,
            from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
        for path in manifest.documents.map(\.file) + manifest.attachments.map(\.file) {
            #expect((path as NSString).lastPathComponent.utf8.count <= 255)
            #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path))
        }
        #expect(manifest.attachments.first?.file.hasSuffix(".png") == true)
    }
}
