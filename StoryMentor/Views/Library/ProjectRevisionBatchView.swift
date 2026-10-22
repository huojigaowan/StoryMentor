import SwiftUI

struct ProjectRevisionBatchView: View {
    @Bindable var coordinator: ProjectRevisionBatchCoordinator
    let onOpenReference: (String) -> Void
    let onPrepare: (UUID) -> Void
    let onShowTrial: (UUID) -> Void
    let onRevert: (UUID) -> Void
    var preparationTitle = "选中原句并带入"
    @State private var showsCompleted = false

    private var items: [ProjectRevisionItem] {
        coordinator.batch.items.filter {
            showsCompleted || ![.reverted, .skipped, .resolved].contains($0.phase)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("跨章修改清单").interfaceFont(.headline)
                    Spacer()
                    Button("重新载入", action: coordinator.reload)
                }
                Text("把审阅建议带回对应原句，逐处试写、审阅和采用。已采用项可逐项撤回；采用后又改过的文稿会要求人工核对。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                Toggle("显示已跳过、已撤回与手动处理的项目", isOn: $showsCompleted)
                    .interfaceFont(.caption)
                if !coordinator.error.isEmpty {
                    Text(coordinator.error).foregroundStyle(.red).textSelection(.enabled)
                }
                if coordinator.batch.items.isEmpty {
                    ContentUnavailableView("还没有修改事项", systemImage: "checklist",
                        description: Text("在全书审阅的分块结果中点“加入修改清单”。"))
                } else {
                    Text("共 \(coordinator.batch.items.count) 项，\(coordinator.batch.items.filter { $0.phase == .applied }.count) 项已采用")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(items) { item in
                            ProjectRevisionItemRow(item: item, coordinator: coordinator,
                                onOpenReference: onOpenReference, onPrepare: onPrepare,
                                onShowTrial: onShowTrial, onRevert: onRevert, preparationTitle: preparationTitle)
                        }
                    }
                }
            }.padding(16)
        }
    }
}

private struct ProjectRevisionItemRow: View {
    let item: ProjectRevisionItem
    let coordinator: ProjectRevisionBatchCoordinator
    let onOpenReference: (String) -> Void
    let onPrepare: (UUID) -> Void
    let onShowTrial: (UUID) -> Void
    let onRevert: (UUID) -> Void
    let preparationTitle: String
    @State private var instruction = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(item.title).interfaceFont(.callout.weight(.semibold)).lineLimit(2)
                Spacer()
                Text(item.phase.title).interfaceFont(.caption).foregroundStyle(.secondary)
            }
            Text(item.quote).interfaceFont(.callout).lineLimit(6).textSelection(.enabled)
            DisclosureGroup("审阅时的原文上下文") {
                Text(item.sourceExcerpt).interfaceFont(.caption).textSelection(.enabled)
            }
            if item.allowsPreparation {
                TextField("这处想怎样改？", text: $instruction, axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.roundedBorder)
                if instruction != item.instruction {
                    Button("保存要求") { perform { try coordinator.updateInstruction(item.id, text: instruction) } }
                }
            } else {
                Text(item.instruction).interfaceFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !item.message.isEmpty { Text(item.message).interfaceFont(.caption).foregroundStyle(.secondary) }
            if let receipt = item.receipt {
                DisclosureGroup("采用与撤回依据") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("采用前").interfaceFont(.caption.weight(.semibold))
                        Text(receipt.original).interfaceFont(.caption).textSelection(.enabled)
                        Text("采用后").interfaceFont(.caption.weight(.semibold))
                        Text(receipt.replacement).interfaceFont(.caption).textSelection(.enabled)
                    }
                }
            }
            HStack {
                Button("前往原文") { onOpenReference(item.reference.stableURL) }
                if item.allowsPreparation && item.phase != .generating {
                    if item.reference.kind == .librarySheet, item.reference.projectID == coordinator.projectID {
                        Button(preparationTitle) {
                            perform {
                                if instruction != item.instruction { try coordinator.updateInstruction(item.id, text: instruction) }
                                onPrepare(item.id)
                            }
                        }
                    }
                    Menu("处理") {
                        Button("已在原文手动处理") { perform { try coordinator.markResolved(item.id) } }
                        Button("跳过这项") { perform { try coordinator.skip(item.id) } }
                    }
                }
                if item.trialID != nil { Button("查看试稿") { onShowTrial(item.id) } }
            }.controlSize(.small)
            if item.receipt != nil, [.applied, .conflict, .reverting].contains(item.phase) {
                Button("核对并撤回这一处") { onRevert(item.id) }
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
        .onAppear { instruction = item.instruction }
        .onChange(of: item.instruction) { old, new in if instruction == old { instruction = new } }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { coordinator.report(error) }
    }
}
