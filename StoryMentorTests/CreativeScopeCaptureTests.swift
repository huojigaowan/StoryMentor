import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeScopeCaptureTests {
    @Test func emptyScreenplayCanStartAtItsInsertionPoint() throws {
        let range = try CreativeScopeCapture.range(in: "", selection: NSRange(location: 0, length: 0), scope: .scene)
        #expect(range == NSRange(location: 0, length: 0))
        #expect(try CreativeScopeCapture.excerpt(in: "", range: range).isEmpty)
        #expect(throws: WorkbenchError.self) {
            try CreativeScopeCapture.range(in: "", selection: range, scope: .selection)
        }
    }

    @Test func currentSceneStopsBeforeTheNextHeading() throws {
        let text = "INT. OFFICE - DAY\n\n她等待。\n\nEXT. STREET - NIGHT\n\n他奔跑。"
        let cursor = (text as NSString).range(of: "等待").location
        let range = try CreativeScopeCapture.range(in: text,
            selection: NSRange(location: cursor, length: 0), scope: .scene)
        #expect(range.location == 0)
        #expect(range.length == (text as NSString).range(of: "EXT. STREET").location)
        #expect(try CreativeScopeCapture.excerpt(in: text, range: range).contains("她等待。"))
    }

    @Test func invalidUTF16SelectionCannotSplitAnEmoji() {
        #expect(throws: WorkbenchError.self) {
            try CreativeScopeCapture.range(in: "😀她等待。",
                selection: NSRange(location: 1, length: 1), scope: .selection)
        }
    }

    @Test func lockedLineIsRejectedBeforeGenerationButOtherTextIsWritable() throws {
        let text = "她进门。\n不许走。\n她转身。"
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: text)
        let lock = TextSpanLock(id: UUID(), excerpt: "不许走。",
            contentHash: LockedBundleStore.hash("不许走。"), createdAt: .now)
        #expect(throws: WorkbenchError.self) {
            try CreativeScopeCapture.protectedSpans(in: source,
                scope: NSRange(location: 0, length: text.utf16.count), locks: [lock])
        }
        let scope = (text as NSString).range(of: "她转身。")
        let protections = try CreativeScopeCapture.protectedSpans(in: source, scope: scope, locks: [lock])
        #expect(protections.count == 1)
        #expect(protections.first?.contentHash == lock.contentHash)
        #expect(protections.first?.range.nsRange == (text as NSString).range(of: lock.excerpt))
    }

    @Test func projectSnapshotIncludesEpisode49AndTheUnsavedCurrentBuffer() {
        let project = StoryProject(title: "测试剧本")
        project.episodes = (1...49).map { StoryEpisode(ordinal: $0, title: "第\($0)集", bodyText: "第\($0)集原文") }
        project.activeEpisodeID = project.episodes[16].id
        project.screenplayText = "第17集尚未自动保存的正文"
        let sources = CreativeProjectSnapshot.capture(project, liveText: "第17集编辑器最新正文")
        #expect(sources.count == 49)
        #expect(sources[16].text == "第17集编辑器最新正文")
        #expect(sources[48].documentID == project.episodes[48].id)
        #expect(sources[48].text == "第49集原文")
    }
}
