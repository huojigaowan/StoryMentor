import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct LibraryGraphPresentationTests {
    @Test func customNodeColorOverridesProjectAndFocusAndCanReset() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let group = LibraryStore.inbox(in: context)
        let sheet = LibraryStore.createSheet(in: group, text: "# 红色文稿", in: context)
        let index = LibraryGraphIndex()
        let canvas = LibraryGraphCanvas(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        canvas.groupTints = [group.id: .systemBlue]
        sheet.graphTint = .red
        var graph = index.graph(of: [sheet], settings: .init(), center: sheet.id)
        canvas.update(graph)
        #expect(graph.nodes.first?.tint == .red)
        #expect(canvas.color(of: 0) == NSColor(LibraryTint.red.color))
        canvas.settings.colorsByProject = false
        #expect(canvas.color(of: 0) == NSColor(LibraryTint.red.color))
        sheet.graphTint = .standard
        #expect(sheet.graphTintRaw == nil)
        graph = index.graph(of: [sheet], settings: .init())
        canvas.settings.colorsByProject = true
        canvas.update(graph)
        #expect(canvas.color(of: 0) == .systemBlue)
    }

    @Test func nodeColorSurvivesReopeningAndCopying() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "graph-color-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var originalID: UUID?
        var copyID: UUID?
        do {
            let container = try LibraryStore.makeContainer(inMemory: false, directory: folder)
            let context = container.mainContext
            let sheet = LibraryStore.createSheet(in: LibraryStore.inbox(in: context), text: "# 想法", in: context)
            sheet.graphTint = .purple
            originalID = sheet.id
            let copy = try #require(LibraryStore.duplicate(sheet, in: context))
            copyID = copy.id
            #expect(copy.graphTint == .purple)
            try LibraryStore.save(context)
        }
        let reopened = try LibraryStore.makeContainer(inMemory: false, directory: folder)
        for id in [try #require(originalID), try #require(copyID)] {
            #expect(try #require(LibraryStore.sheet(id, in: reopened.mainContext)).graphTint == .purple)
        }
    }


    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(6)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func pressFullScreenButton(in view: NSView?, identifier: String = "library.graph.fullscreen") -> Bool {
        var queue: [Any] = view.map { [$0] } ?? []
        var visited = Set<ObjectIdentifier>()
        while !queue.isEmpty {
            guard let object = queue.removeFirst() as? NSObject,
                  visited.insert(ObjectIdentifier(object)).inserted else { continue }
            let element: AnyObject = object
            if element.accessibilityRole?() == .button,
               element.accessibilityIdentifier?() == identifier {
                return element.accessibilityPerformPress?() ?? false
            }
            if let children = element.accessibilityChildren?() { queue.append(contentsOf: children) }
            if let view = object as? NSView { queue.append(contentsOf: view.subviews) }
        }
        return false
    }
}
