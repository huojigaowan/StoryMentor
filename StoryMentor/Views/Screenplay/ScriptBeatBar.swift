import SwiftUI

/// 正文页顶上的一条：本集大纲上的节拍，点一下到那一页。
struct ScriptBeatBar: View {
    let controller: ScreenplayPlanningController
    @AppStorage(ScreenplayPlanningMode.storageKey) private var modeRaw = ScreenplayPlanningMode.script.rawValue

    var body: some View {
        let page = Double(controller.session.editor.currentPage)
        HStack(spacing: 6) {
            if let found = controller.deskBeats() {
                Text("第\(controller.deskEpisode)集 · \(found.lane)")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(found.beats.enumerated()), id: \.element.id) { index, beat in
                            if index > 0 {
                                Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                            }
                            let here = page >= beat.start.rounded(.down) && page < max(beat.end, beat.start + 1)
                            Button { controller.showPage(beat.start) } label: {
                                Text(beat.title.isEmpty ? "未命名" : beat.title)
                                    .interfaceFont(.system(size: 11, weight: here ? .semibold : .regular))
                                    .lineLimit(1)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Capsule().fill(here ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .help("第" + ScreenplayTimelineSlot.pageLabel(beat.start) + "页起；点一下到那一页")
                        }
                    }
                }
            } else {
                Text("第\(controller.deskEpisode)集还没有大纲")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                Button("去节拍板") { openBoard() }
                    .buttonStyle(.link)
                    .interfaceFont(.caption)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .accessibilityIdentifier("screenplay.desk.beat-bar")
    }

    /// 先把正文存下，再去节拍板
    private func openBoard() {
        ScreenplayEditorSync.flush(projectID: controller.session.project.id)
        modeRaw = ScreenplayPlanningMode.plan.rawValue
    }
}
