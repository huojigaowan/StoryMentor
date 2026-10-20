import SwiftUI

struct CreativeStoryMemoryPresentation: Identifiable {
    let id = UUID()
    let projectID: UUID
    let documentID: UUID
    let sources: [CreativeDocumentSnapshot]
    let store: LockedBundleStore
}

/// Evidence belongs to this sheet, so reading a source never competes with the
/// manuscript inspector's separate evidence presentation.
struct CreativeStoryMemorySheet: View {
    let presentation: CreativeStoryMemoryPresentation
    let canLocate: (CreativeEvidenceReference) -> Bool
    let onLocate: (CreativeEvidenceReference) -> Void
    @State private var evidence: CreativeEvidenceReaderRequest?
    @State private var hasUnrecordedInput = false

    var body: some View {
        CreativeStoryMemoryView(projectID: presentation.projectID,
            documentID: presentation.documentID, sources: presentation.sources,
            store: presentation.store, onOpenSource: { evidence = $0 },
            onUnrecordedInputChanged: { hasUnrecordedInput = $0 })
            .sheet(item: $evidence) { request in
                CreativeEvidenceReader(request: request,
                    canLocateInCurrentDocument: !hasUnrecordedInput && canLocate(request.evidence)) {
                    guard !hasUnrecordedInput else { return }
                    onLocate(request.evidence)
                }
            }
    }
}
