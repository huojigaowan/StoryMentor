import SwiftUI

struct CreativeEvidenceReaderRequest: Identifiable {
    var id: UUID { evidence.id }
    let evidence: CreativeEvidenceReference
    let source: CreativeDocumentSnapshot
    var contextLabel = "本次请求实际读取的原文快照"
}

/// Read the exact snapshot the model saw without abandoning the current draft.
struct CreativeEvidenceReader: View {
    let request: CreativeEvidenceReaderRequest
    let canLocateInCurrentDocument: Bool
    let onLocate: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.evidence.title).interfaceFont(.title2)
                    Text(request.contextLabel).interfaceFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !surrounding.before.isEmpty {
                        Text(surrounding.before).foregroundStyle(.secondary)
                    }
                    Text(request.evidence.quote)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                    if !surrounding.after.isEmpty {
                        Text(surrounding.after).foregroundStyle(.secondary)
                    }
                }
                .interfaceFont(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !request.evidence.note.isEmpty {
                Text(request.evidence.note).interfaceFont(.callout).textSelection(.enabled)
            }
            if canLocateInCurrentDocument {
                HStack {
                    Spacer()
                    Button("在当前正文中选中") { onLocate(); dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 540, idealWidth: 650, minHeight: 420, idealHeight: 600)
        .writingToolsBehavior(.disabled)
    }

    private var surrounding: (before: String, after: String) {
        guard request.source.contentHash == request.evidence.sourceHash,
              let range = Range(request.evidence.range.nsRange, in: request.source.text),
              NSRange(range, in: request.source.text) == request.evidence.range.nsRange else { return ("", "") }
        return (String(request.source.text[..<range.lowerBound].suffix(700)),
                String(request.source.text[range.upperBound...].prefix(700)))
    }
}
