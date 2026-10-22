import SwiftUI

/// 八卦戏理页：左边是周天罗盘，右边是固定详情栏。
/// 工序一路排下去：问卦 → 起卦 → 解卦 → 立世界 → 生旦谱 → 周天折 → 排场录 → 分集纪。
/// 每一道都是一次独立的推演，前一道的成果是后一道的输入，作者可以只重推某一道。
/// 页面出现时读一遍正文：生旦谱里的人出场在哪几集、每折之下各集写到哪。
struct ScreenplayYinYangBaguaWorkspace: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings

    private var session: BaguaRitualSession { controller.baguaRitualSession }
    private let gold = Color(red: 0.95, green: 0.82, blue: 0.40)

    var body: some View {
        VStack(spacing: 0) {
            stageBar
            Divider()

            HStack(spacing: 0) {
                BaguaRitualCompass(
                    session: session,
                    stage: session.stage,
                    isMainBrainAdopted: controller.isBaguaMainBrainAdopted,
                    onAdoptMainBrain: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                            controller.adoptBaguaRitualMainBrain()
                        }
                    }
                ) { trigram in
                    controller.selectTrigram(trigram)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                BaguaRitualInspector(controller: controller)
                    .frame(width: 440)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            footerBar
        }
        .background(Color(red: 0.06, green: 0.07, blue: 0.09))
        .onAppear {
            controller.loadBaguaRitualIfNeeded()
            controller.refreshBaguaAppearances()
            controller.refreshBaguaFoldProgress()
            if session.selectedTrigram == nil {
                controller.selectTrigram(.zhen)
            }
        }
    }

    // MARK: - 工序条

    private var stageBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 14))
                    .foregroundColor(gold)
                Text("八卦周天 · 起卦演算")
                    .interfaceFont(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
            }

            Spacer(minLength: 12)

            HStack(spacing: 4) {
                ForEach(BaguaRitualStage.allCases) { stage in
                    stageStep(stage)
                }
            }

            Spacer(minLength: 12)

            if session.isRunning {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.small)
                    Text(session.runningNote ?? "\(session.runningStage?.title ?? "")推演中")
                        .interfaceFont(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(session.lastGeneratedAt == nil ? "尚未起卦" : "演算已更新")
                    .interfaceFont(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Button {
                session.reset()
                controller.selectTrigram(.zhen)
            } label: {
                Label("重来", systemImage: "arrow.counterclockwise")
                    .interfaceFont(.system(size: 10))
            }
            .buttonStyle(.borderless)
            .help("清空这一次演算，回到问卦")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(red: 0.09, green: 0.10, blue: 0.13))
    }

    private func stageStep(_ stage: BaguaRitualStage) -> some View {
        let done = session.isComplete(stage)
        let current = session.stage == stage
        return Button {
            session.stage = stage
        } label: {
            HStack(spacing: 4) {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9))
                        .foregroundColor(Color(red: 0.45, green: 0.85, blue: 0.55))
                } else {
                    Text("\(stage.rawValue + 1)")
                        .font(.system(size: 8, weight: .bold))
                        .frame(width: 12, height: 12)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                }
                Text(stage.title)
                    .interfaceFont(.system(size: 10, weight: current ? .bold : .regular))
                    .lineLimit(1)
            }
            .foregroundColor(current ? .black : .white.opacity(done ? 0.9 : 0.55))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(current ? gold : Color.white.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
        .help(stage.subtitle)
    }

    // MARK: - 底栏

    private var footerBar: some View {
        HStack(spacing: 14) {
            Text("一阴一阳之谓道")
                .interfaceFont(.system(size: 10))
                .foregroundColor(gold.opacity(0.9))
            Text("帝出乎震，齐乎巽，相见乎离，致役乎坤，说言乎兑，战乎乾，劳乎坎，成言乎艮")
                .interfaceFont(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("卦由程序算定，AI 只读象落戏；不判吉凶，不替作者定人物命运")
                .interfaceFont(.system(size: 9))
                .foregroundStyle(.white.opacity(0.35))
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(red: 0.05, green: 0.06, blue: 0.08))
    }
}
