import SwiftUI

/// Readable paragraphs with inline Markdown, rather than raw model markup.
struct WorkshopReadingText: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                if let option = option(paragraph) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(inline(option.title)).font(.system(size: 16, weight: .semibold))
                        if !option.body.isEmpty { Text(inline(option.body)).font(.system(size: 16, weight: .regular)).lineSpacing(7) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14))
                } else {
                    Text(inline(paragraph)).font(.system(size: 16, weight: .regular)).lineSpacing(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.textSelection(.enabled)
    }
    private var paragraphs: [String] {
        text.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private func inline(_ value: String) -> AttributedString {
        (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    }
    private func option(_ paragraph: String) -> (title: String, body: String)? {
        let lines = paragraph.components(separatedBy: "\n")
        guard let first = lines.first else { return nil }
        let prefixes = ["A.", "B.", "C.", "A、", "B、", "C、", "方向A", "方向B", "方向C", "方案一", "方案二", "方案三"]
        guard prefixes.contains(where: { first.hasPrefix($0) }), lines.count > 1 else { return nil }
        return (first, lines.dropFirst().joined(separator: "\n"))
    }
}

struct WorkshopStateLabel: View {
    let state: WorkshopLockState
    var body: some View {
        Label(state == .needsReview ? "待复核" : (state == .locked ? "已锁定" : "草案"),
              systemImage: state == .draft ? "pencil" : (state == .locked ? "lock.fill" : "exclamationmark.circle"))
            .font(.caption).foregroundStyle(state == .needsReview ? Color.orange : Color.secondary)
    }
}
