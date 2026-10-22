import SwiftUI

// MARK: 右栏：接着写（停笔代选）

/// 停笔代选 at the top of the review column: three 走向 for where the caret
/// is; the author picks one, the AI writes 4–6 拍, the author reads them and
/// puts them on the paper (one ⌘Z) or goes back to the 走向.
struct ScriptContinueSection: View {
    let controller: ScreenplayPlanningController
    @Binding var notice: String?
    @Environment(AISettingsStore.self) private var aiSettings

    private var desk: ScriptDeskSession { controller.desk }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("接着写").interfaceFont(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                if desk.sending == .directions || desk.sending == .draft {
                    ProgressView().controlSize(.small)
                    Button("停止") { desk.stop() }.buttonStyle(.borderless)
                } else {
                    Button(desk.directions.isEmpty ? "给三个走向" : "换三个走向") {
                        controller.askDirections(settings: aiSettings)
                    }
                    .disabled(desk.isSending)
                    .help("AI 读光标前的正文、这一拍的大纲和账本，给三种接下来的走法；点了才发。")
                }
            }
            if let draft = desk.draft {
                draftView(draft)
            } else if !desk.directions.isEmpty {
                if let beat = desk.point?.beat {
                    Text("这一拍：" + beat).interfaceFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                ForEach(desk.directions) { direction in
                    directionView(direction)
                }
            } else {
                Text("停笔时点「给三个走向」：AI 读光标前的正文、本集大纲的这一拍和账本，给三种接下来的走法（节奏、谁的情绪怎么变、走位、让谁知道什么）。选一个，它写 4～6 拍，你看过再上纸。")
                    .interfaceFont(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.06)))
        .accessibilityIdentifier("screenplay.desk.continue")
    }

    private func directionView(_ direction: ScriptDirection) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(direction.title).interfaceFont(.system(size: 12, weight: .semibold))
                if let mechanism = direction.mechanism {
                    Text(mechanism).interfaceFont(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().strokeBorder(Color.secondary.opacity(0.4)))
                        .help("手段：选过的手段，之后的走向会换一种")
                }
            }
            row("节奏", direction.pacing)
            row("情绪", direction.emotion)
            row("走位", direction.blocking)
            row("信息", direction.disclosure)
            if let cost = direction.cost { row("代价", cost) }
            Button("按这个写") { controller.writeDraft(direction, settings: aiSettings) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(desk.isSending)
                .padding(.top, 2)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.07)))
    }

    private func draftView(_ draft: ScriptDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("照「\(draft.direction.title)」写的 \(draft.lines.count) 段")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(draft.lines.enumerated()), id: \.offset) { _, line in
                    Text(line.text)
                        .interfaceFont(.system(size: 12, weight: line.element == .sceneHeading || line.element == .character ? .semibold : .regular))
                        .padding(.leading, indent(line.element))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
            HStack(spacing: 8) {
                Button("上纸") { notice = controller.placeDraft() }
                    .buttonStyle(.borderedProminent)
                    .help("接在光标那一段后面（⌘Z 撤销）")
                Button("重写") { controller.writeDraft(draft.direction, settings: aiSettings) }
                    .disabled(desk.isSending)
                Button("换一个走向") { desk.dropDraft() }
                    .buttonStyle(.borderless)
            }
            .controlSize(.small)
        }
    }

    private func indent(_ element: FountainElementType) -> CGFloat {
        switch element {
        case .character: 70
        case .parenthetical: 50
        case .dialogue, .dualDialogue: 30
        case .transition: 120
        default: 0
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        Text("\(title)：\(value)").interfaceFont(.caption).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: 右栏：核对这一场

/// 核对这一场: the scene at the caret read against the ledger — who says
/// what they cannot know yet, a locked rule broken, a state that does not
/// match, time or cause that does not join, something used before it was
/// set up. Each on the scene's own words; 改这一段 only rewrites that paragraph.
struct ScriptCheckSection: View {
    let controller: ScreenplayPlanningController
    @Binding var notice: String?
    @Environment(AISettingsStore.self) private var aiSettings

    private var desk: ScriptDeskSession { controller.desk }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("核对这一场").interfaceFont(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                if desk.sending == .check {
                    ProgressView().controlSize(.small)
                    Button("停止") { desk.stop() }.buttonStyle(.borderless)
                } else {
                    Button("核对") { controller.checkScene(settings: aiSettings) }
                        .disabled(desk.isSending)
                        .help("AI 对照账本读光标所在的这一场：谁说出了还不知道的事、哪里违背了铁律、状态对不上、时间与因果接不上、用到了前面没交代的东西。只指出，不改。")
                }
            }
            if let check = desk.check {
                if check.findings.isEmpty {
                    Text("\(check.place)：和账本、前文没有找到对不上的地方。").interfaceFont(.caption).foregroundStyle(.secondary)
                } else {
                    Text("\(check.place)：\(check.findings.count) 处").interfaceFont(.caption).foregroundStyle(.secondary)
                    ForEach(check.findings) { finding in
                        findingView(finding)
                    }
                }
            } else {
                Text("写完一场点「核对」：AI 先替每个人想清楚他此刻知道什么、不知道什么，再对照账本里的铁律、人物和道具逐句看。")
                    .interfaceFont(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("screenplay.desk.check")
    }

    private func findingView(_ finding: ScriptSceneFinding) -> some View {
        let key = "finding:\(finding.id.uuidString)"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(Color.red).frame(width: 7, height: 7)
                Text(finding.kind.title).interfaceFont(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                Button("知道了") { desk.dropFinding(finding.id) }
                    .buttonStyle(.borderless)
                    .interfaceFont(.caption)
            }
            Text("「\(finding.quote)」").interfaceFont(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Text(finding.why).interfaceFont(.caption).fixedSize(horizontal: false, vertical: true)
            if let fact = finding.fact {
                Text("账本：" + fact).interfaceFont(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let options = desk.options[key] {
                ForEach(options) { option in
                    Button {
                        notice = controller.applyRepair(option, to: finding)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            if !option.label.isEmpty {
                                Text(option.label).interfaceFont(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            Text(option.text).interfaceFont(.caption).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .help("换上这一段（⌘Z 撤销）")
                }
            }
            HStack(spacing: 8) {
                Button("找到它") { notice = controller.locate(finding) }
                if desk.sending == .craft(key) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(desk.options[key] == nil ? "给几个改法" : "再给几个") {
                        controller.repair(finding, settings: aiSettings)
                    }
                    .disabled(desk.isSending)
                    .help("AI 只改这一段，让它和账本、前文对上；点一个换上")
                }
            }
            .controlSize(.small)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.red.opacity(0.06)))
    }
}
