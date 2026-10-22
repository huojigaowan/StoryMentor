import SwiftUI

/// A settings change needs an author's judgment; it is not evidence that the
/// candidate is wrong. A failed read, however, cannot be acknowledged away.
struct CreativeReferenceReviewNotice: View {
    @Bindable var session: CreativeRevisionSession
    var onViewReferences: (() -> Void)?
    var onRetry: (() -> Void)?

    var body: some View {
        if !session.referenceChangeMessage.isEmpty && !session.isApplied && !session.isReverted {
            VStack(alignment: .leading, spacing: 7) {
                Label(session.referenceCheckError.isEmpty ? "生成时的设定需要核对" : "暂时无法核对设定",
                      systemImage: "exclamationmark.triangle")
                    .interfaceFont(.callout.weight(.medium))
                    .foregroundStyle(.orange)
                Text(session.referenceChangeMessage)
                    .interfaceFont(.caption)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    if let onViewReferences {
                        Button("查看这一笔的依据", action: onViewReferences)
                    }
                    if session.referenceCheckError.isEmpty {
                        if session.referenceReviewRequired {
                            Button("已核对，允许留下", action: session.acknowledgeReferenceChanges)
                                .disabled(session.isSending)
                        } else {
                            Label("已核对；点“留下”才写进正文", systemImage: "checkmark")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button("重新核对", action: session.refreshReferenceState)
                    }
                    if let onRetry { Button("按现在的设定再试", action: onRetry).disabled(session.isSending) }
                }
                .interfaceFont(.caption)
                .buttonStyle(.borderless)
            }
            .accessibilityIdentifier("authoring.reference-review")
        }
    }
}
