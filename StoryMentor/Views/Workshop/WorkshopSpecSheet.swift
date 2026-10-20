import SwiftUI

struct WorkshopSpecSheet: View {
    let session: WorkshopSession
    @Environment(\.dismiss) private var dismiss
    @State private var spec = SeriesPlanSpec(episodeCount: 10, ending: "")
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("项目规格").font(.title2.weight(.semibold))
            Form {
                TextField("计划集数", value: $spec.episodeCount, format: .number)
                TextField("每集秒数", value: $spec.targetDurationSeconds, format: .number)
                TextField("每集目标字数", value: $spec.targetBodyCharacters, format: .number)
                TextField("预算上限（美元，可空）", text: $spec.budgetUSDText)
            }
            Text("篇幅变化只提醒单集正文及引用它的元素复核。其他故事元素仍可独立讨论与确认。")
                .font(.callout).foregroundStyle(.secondary)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Spacer()
                    Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("保存") {
                        do { try session.saveSpec(spec); dismiss() } catch { self.error = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
                .buttonStyle(.glass)
            }
        }.padding(24).frame(width: 440).task { spec = session.document.spec }
    }
}
