import SwiftUI

/// Disclosure stays local to the inspector. Looking at a past request must not
/// rerun retrieval or replace it with the project's current materials.
struct CreativeReferencePanel: View {
    let inventory: CreativeReferenceInventory?
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup("本次参考", isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                if let inventory, inventory.schemaVersion == 1 {
                    Text(inventory.summary)
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                    Text("以下是这次请求实际提供的内容。列入目录不等于提供了正文，也不代表已通过全剧检查。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                    ForEach(CreativeReferenceInventory.Category.allCases, id: \.self) { category in
                        let entries = inventory.entries.filter { $0.category == category }
                        if !entries.isEmpty {
                            categorySection(category, entries: entries)
                        }
                    }
                    if inventory.omittedConversationMessages > 0 {
                        Text("较早的 \(inventory.omittedConversationMessages) 条讨论因篇幅限制未提供。")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("这条记录没有可用的逐项参考快照，无法确认每份正文、资料和大纲的实际提供范围。保留的原文依据仍可在下方查看。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
        }
        .interfaceFont(.callout)
        .accessibilityIdentifier("creative.reference-inventory")
    }

    private func categorySection(_ category: CreativeReferenceInventory.Category,
                                 entries: [CreativeReferenceInventory.Entry]) -> some View {
        DisclosureGroup("\(category.title) · \(entries.count) 项") {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(entries) { entry in
                    CreativeReferenceRow(entry: entry)
                    if entry.id != entries.last?.id { Divider() }
                }
            }
            .padding(.top, 8)
        }
        .interfaceFont(.caption)
    }
}

private struct CreativeReferenceRow: View {
    let entry: CreativeReferenceInventory.Entry
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if entry.parts.isEmpty {
                label
            } else {
                DisclosureGroup(isExpanded: $isExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(entry.parts) { part in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(part.label).interfaceFont(.caption2).foregroundStyle(.secondary)
                                if part.text.count > 1_600 {
                                    CreativeManuscriptPreview(text: part.text,
                                        accessibilityLabel: "这次实际提供的参考原文，只读，可滚动、选择和复制")
                                        .frame(height: 220)
                                } else {
                                    Text(part.text).interfaceFont(.callout).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: { label }
            }
            Text(entry.detail).interfaceFont(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.title).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(entry.coverage.title).interfaceFont(.caption2).foregroundStyle(.secondary)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
