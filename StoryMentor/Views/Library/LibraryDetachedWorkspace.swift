import AppKit
import Observation
import SwiftData
import SwiftUI

extension Notification.Name {
    static let openPrimaryWritingWorkspace = Notification.Name("StoryMentor.openPrimaryWritingWorkspace")
}

@MainActor
enum PrimaryWritingWorkspaceRoute {
    struct Request {
        var projectID: UUID?
        var newProject: Bool
        var deleteProject: Bool
    }
    // Opening a closed Window is asynchronous. Keep the route until its view
    // is ready, so a notification delivered before mounting cannot lose it.
    static var pending: Request?

    static func take() -> Request? {
        defer { pending = nil }
        return pending
    }
}

@MainActor @Observable
final class LibraryDetachedNavigation {
    static let shared = LibraryDetachedNavigation()
    private(set) var pending: [UUID: UnifiedDocumentReference] = [:]

    func request(_ reference: UnifiedDocumentReference) {
        pending[reference.documentID] = reference
    }

    func finish(_ reference: UnifiedDocumentReference) {
        if pending[reference.documentID] == reference { pending[reference.documentID] = nil }
    }
}

/// A second library workspace has its own selection, panes and undo managers.
/// Shared editor synchronization keeps open copies of a sheet in agreement.
struct LibraryDetachedWorkspace: View {
    let sheetID: UUID
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Query private var projects: [StoryProject]
    @State private var model: LibraryWorkspaceModel
    @State private var didOpen = false

    init(sheetID: UUID) {
        self.sheetID = sheetID
        _model = State(initialValue: LibraryWorkspaceModel(sync: .shared,
            persistenceNamespace: "document-" + sheetID.uuidString))
    }

    var body: some View {
        LibraryWorkspaceView(model: model, screenplayProjects: projects,
            onOpenScreenplay: { showPrimary(projectID: $0) },
            onNewScreenplay: { showPrimary(newProject: true) },
            onDeleteScreenplay: { showPrimary(projectID: $0, deleteProject: true) },
            onShowScreenplay: { showPrimary() })
            .task {
                guard !didOpen else { consumeNavigation(); return }
                didOpen = true
                guard let sheet = LibraryStore.sheet(sheetID, in: context), !LibraryStore.isInTrash(sheet) else {
                    model.errorMessage = "这篇文稿已删除或移入废纸篓。"
                    consumeNavigation()
                    return
                }
                model.openProjectID = sheet.group?.root.kind == .project ? sheet.group?.root.id : nil
                model.sidebarSelection = sheet.group.map { .group($0.id) } ?? .allNotes
                model.sheetSelection = [sheet.id]
                model.open(.sheets([sheet.id]))
                consumeNavigation()
            }
            .onChange(of: LibraryDetachedNavigation.shared.pending[sheetID]) { _, _ in
                if didOpen { consumeNavigation() }
            }
            .onDisappear { model.flush(context) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                model.flush(context)
            }
    }

    private func consumeNavigation() {
        guard let reference = LibraryDetachedNavigation.shared.pending[sheetID] else { return }
        defer { LibraryDetachedNavigation.shared.finish(reference) }
        do {
            guard reference.kind == .librarySheet, reference.documentID == sheetID,
                  let sheet = LibraryStore.sheet(sheetID, in: context), !LibraryStore.isInTrash(sheet) else {
                throw WorkbenchError.message("链接指向的文稿已删除或移入废纸篓。")
            }
            try model.prepareToClose(context)
            try LibraryEditorSync.publishOpenEditors(sheetIDs: [sheet.id])
            let location: Int
            if let anchor = reference.anchor {
                guard let found = LibraryDocumentLink.location(of: anchor, in: sheet.text) else {
                    throw WorkbenchError.message("找不到引用中的标题或段落“\(anchor)”，请核对原文是否已经改动。")
                }
                location = found
            } else { location = 0 }
            model.openProjectID = sheet.group?.root.kind == .project ? sheet.group?.root.id : nil
            model.sidebarSelection = sheet.group.map { .group($0.id) } ?? .allNotes
            model.sheetSelection = [sheet.id]
            let tab = model.open(.sheets([sheet.id]))
            tab.session.wantsFocus = true
            if tab.session.sheetStart?(sheet.id) != nil {
                tab.session.reveal(location, in: sheet.id, flashes: reference.anchor != nil)
            } else {
                // SwiftUI has not installed the new document's native buffer
                // yet; preserve the anchor until that editor attaches.
                tab.session.pendingReveal = (sheet.id, location)
            }
        } catch { model.errorMessage = error.localizedDescription }
    }

    private func showPrimary(projectID: UUID? = nil, newProject: Bool = false, deleteProject: Bool = false) {
        model.flush(context)
        PrimaryWritingWorkspaceRoute.pending = .init(projectID: projectID,
            newProject: newProject, deleteProject: deleteProject)
        openWindow(id: "screenplay")
        NotificationCenter.default.post(name: .openPrimaryWritingWorkspace, object: nil)
    }
}
