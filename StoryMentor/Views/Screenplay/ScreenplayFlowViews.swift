import SwiftUI

/// A thin ring for progress.
struct ScreenplayProgressRing: View {
    let progress: Double
    var size: CGFloat = 13
    var tint: Color = .accentColor

    var body: some View {
        ZStack {
            Circle().stroke(.secondary.opacity(0.3), lineWidth: 2)
            Circle()
                .trim(from: 0, to: max(0, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 本集 against the 作品框架's length: "本集 312 / 375–500 字" and a thin
/// bar that fills as the episode is written. Past the most it turns orange.
struct ScreenplayEpisodeTargetLabel: View {
    let measure: Double
    let frame: WorkFrame

    var body: some View {
        if let target = frame.target, let label = frame.lengthLabel {
            let least = Double(max(1, target.lowerBound))
            let reached = measure >= least
            let over = target.upperBound > target.lowerBound && measure > Double(target.upperBound)
            let about = frame.unit == .characters ? "" : "约 "
            HStack(spacing: 5) {
                ProgressView(value: min(1, measure / least))
                    .progressViewStyle(.linear)
                    .controlSize(.mini)
                    .frame(width: 40)
                    .tint(reached ? .green : .accentColor)
                Text("本集 \(about)\(ScreenplayFlow.format(measure)) / \(label)")
                    .monospacedDigit()
                    .foregroundStyle(over ? Color.orange : Color.secondary)
                if reached && !over {
                    Image(systemName: "checkmark").foregroundStyle(.green)
                }
            }
            .help(explanation(reached: reached, over: over))
            .accessibilityElement(children: .combine)
        }
    }

    private func explanation(reached: Bool, over: Bool) -> String {
        let unit = frame.unit == .characters
            ? "中文每字计 1，英文每词计 1，不计空格与标点。"
            : "按中文剧本的语速估算，一页约一分钟。"
        let state = over ? "比作品框架里写的最多还长。" : reached ? "这一集写够了。" : "作品框架里写的篇幅。"
        return state + unit
    }
}
