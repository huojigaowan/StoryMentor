import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The author-visible source, without the layout transformations used by PDF
/// or FDX. Capture before presenting a panel so later redraws cannot change it.
@MainActor
enum ScreenplayTextExport {
    static func capture(session: ScreenplayStudioSession) throws -> String {
        guard session.isCurrentDocument, !session.editor.hasMarkedText,
              let text = session.editor.flushEditing() else {
            throw WorkbenchError.message("请在当前剧本完成输入后再导出。")
        }
        session.project.screenplayText = text
        session.project.currentEpisode?.bodyText = text
        try session.modelContext.save()
        return text
    }
}

final class ScreenplayPlainTextDocument: WritableDocument {
    nonisolated static var writableContentTypes: [UTType] { [.utf8PlainText] }
    private let data: Data
    init(text: String) { data = Data(text.utf8) }

    nonisolated func writer(configuration: sending WriteConfiguration) -> sending FileWrapperDocumentWriter<Data> {
        FileWrapperDocumentWriter(configuration) { snapshot, _ in FileWrapper(regularFileWithContents: snapshot) }
    }

    func snapshot(contentType: UTType) async throws -> sending Data { data }
}
