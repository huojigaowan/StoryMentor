import SwiftUI

/// Puts one 资料 entry onto an episode's outline by number, for episodes
/// other than the one open.
struct ScreenplayBeatEditor: View {
    let controller: ScreenplayPlanningController
    let beat: ScreenplayBeat
    @State private var scheduled: Bool
    @State private var episode: Int
    @State private var lane: String
    @Environment(\.dismiss) private var dismiss

    init(controller: ScreenplayPlanningController, beat: ScreenplayBeat) {
        self.controller = controller
        self.beat = beat
        let slot = controller.plan.slot(for: beat.id)
        _scheduled = State(initialValue: slot?.episode != nil)
        _episode = State(initialValue: slot?.episode ?? controller.outlineEpisode)
        _lane = State(initialValue: slot?.lane ?? controller.plan.lanes[0].id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("排进大纲").interfaceFont(.title2.bold())
            Text(beat.title.isEmpty ? "未命名节拍" : beat.title).foregroundStyle(.secondary)
            Divider()
            Toggle("排进大纲", isOn: $scheduled)
            HStack(spacing: 12) {
                Text("第")
                TextField("集", value: $episode, format: .number.grouping(.never))
                    .frame(width: 56).textFieldStyle(.roundedBorder)
                Stepper("集", value: $episode, in: 1...ScreenplayStoryPlan.maximumEpisode).labelsHidden()
                Text("集")
                Picker("放在", selection: $lane) {
                    ForEach(controller.plan.lanes) { Text($0.title).tag($0.id) }
                }
                .frame(width: 190)
            }
            .disabled(!scheduled)
            Text("写第 \(max(1, episode)) 集时，这张卡片会按它在大纲上的位置交给 AI；没排进大纲的卡片不会。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    controller.schedule(beat.id, episode: scheduled ? min(ScreenplayStoryPlan.maximumEpisode, max(1, episode)) : nil,
                                        lane: lane)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 520)
    }
}
