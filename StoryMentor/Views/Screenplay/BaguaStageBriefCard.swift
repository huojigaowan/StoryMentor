import SwiftUI

// MARK: - 作品框架

/// 八卦页顶部的作品框架：类型、时代与世界、集数、每集篇幅。试一笔与各道推演都读它。
/// 没写类型时展开；写完收成一行，点一下再展开改。打开时定好开合，边打字边存也不会忽然收起。
struct BaguaFrameSection: View {
    let controller: ScreenplayPlanningController
    @State private var expanded: Bool?

    var body: some View {
        let frame = controller.frame
        let isOpen = expanded ?? !frame.hasGenre
        VStack(alignment: .leading, spacing: 8) {
            Button {
                expanded = !isOpen
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(BaguaPalette.gold)
                    Text("作品框架")
                        .interfaceFont(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    Text(frame.hasGenre ? frame.summary : "还没写类型：AI 不替你猜这是什么戏")
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(frame.hasGenre ? .white.opacity(0.6) : BaguaPalette.hook)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("类型、时代、集数与每集篇幅；只由你写")

            if isOpen {
                WorkFrameForm(projectID: controller.session.project.id,
                              fallbackEpisodes: max(1, controller.session.project.episodes.count))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
        .onAppear {
            if expanded == nil { expanded = !controller.frame.hasGenre }
        }
    }
}

// MARK: - 问卡

/// 一道工序推演之前先问作者。卡上依次是：这一道做什么；作品框架里这一道要用的几栏
/// （立世界的时代，排场录与分集纪的集数、篇幅、收场）；程序写定的几问；AI 的追问；你的想法。
/// 都可以不答（只有立世界要先有时代）；点「按这些推演」才调模型。推过的工序收成一行，展开后改了再重推。
struct BaguaStageBriefCard: View {
    let controller: ScreenplayPlanningController
    let stage: BaguaRitualStage
    @State private var expanded: Bool?

    var body: some View {
        let done = controller.baguaRitualSession.isComplete(stage)
        let isOpen = expanded ?? !done
        VStack(alignment: .leading, spacing: 10) {
            BaguaBriefHeader(stage: stage, done: done, isOpen: isOpen) {
                expanded = !isOpen
            }
            if isOpen {
                BaguaBriefIntro(stage: stage)
                BaguaBriefFrameInputs(controller: controller, stage: stage)
                BaguaBriefFixedQuestions(controller: controller, stage: stage)
                BaguaBriefAskedQuestions(controller: controller, stage: stage)
                BaguaBriefNoteField(controller: controller, stage: stage)
                BaguaBriefActions(controller: controller, stage: stage, done: done)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(BaguaPalette.gold.opacity(0.28), lineWidth: 1))
        .accessibilityIdentifier("screenplay.baguaBrief")
    }
}

struct BaguaBriefHeader: View {
    let stage: BaguaRitualStage
    let done: Bool
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(BaguaPalette.gold)
                Text(done ? "重推\(stage.title)之前，改改你的想法" : "推演\(stage.title)之前，先听你说几句")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct BaguaBriefIntro: View {
    let stage: BaguaRitualStage

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(stage.briefIntro)
                .interfaceFont(.system(size: 10))
                .foregroundColor(.white.opacity(0.72))
                .fixedSize(horizontal: false, vertical: true)
            Text("都可以不答。你说的名字、人物与画面会原样用上，前面各道说过的也一直算数；换卦也留着。")
                .interfaceFont(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 作品框架里这一道要用的几栏：立世界的时代与世界，排场录的集数与篇幅，分集纪的集数与收场
struct BaguaBriefFrameInputs: View {
    let controller: ScreenplayPlanningController
    let stage: BaguaRitualStage

    var body: some View {
        let projectID = controller.session.project.id
        let fallback = max(1, controller.session.project.episodes.count)
        switch stage {
        case .world:
            BaguaWorldFrameField(controller: controller)
        case .staging:
            VStack(alignment: .leading, spacing: 6) {
                WorkFrameRow(label: "集数") {
                    WorkFrameEpisodeCountField(projectID: projectID, fallback: fallback)
                }
                WorkFrameRow(label: "篇幅") {
                    WorkFrameLengthField(projectID: projectID)
                }
            }
        case .episodes:
            VStack(alignment: .leading, spacing: 6) {
                WorkFrameRow(label: "集数") {
                    WorkFrameEpisodeCountField(projectID: projectID, fallback: fallback)
                }
                BaguaEndingPicker(controller: controller)
            }
        default:
            EmptyView()
        }
    }
}

/// 程序写定的几问
struct BaguaBriefFixedQuestions: View {
    let controller: ScreenplayPlanningController
    let stage: BaguaRitualStage

    var body: some View {
        ForEach(stage.briefQuestions) { question in
            BaguaQuestionRow(
                question: question.question,
                options: question.options,
                placeholder: question.placeholder,
                answer: answerBinding(question.question),
                onCommit: { controller.flushBaguaEdits() }
            )
        }
    }

    private func answerBinding(_ question: String) -> Binding<String> {
        Binding(
            get: { controller.baguaRitualSession.brief(for: stage).answer(to: question) },
            set: { controller.setBaguaBriefAnswer($0, question: question, stage: stage) }
        )
    }
}

/// AI 的追问：答过的一直留着，没答的再问时换新
struct BaguaBriefAskedQuestions: View {
    let controller: ScreenplayPlanningController
    let stage: BaguaRitualStage

    var body: some View {
        let questions = controller.baguaRitualSession.brief(for: stage).questions
        if !questions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("AI 想问你")
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(BaguaPalette.gold)
                ForEach(questions) { question in
                    BaguaQuestionRow(
                        question: question.question,
                        note: question.note,
                        options: question.options,
                        answer: answerBinding(question.question),
                        onCommit: { controller.flushBaguaEdits() }
                    )
                }
            }
        }
    }

    private func answerBinding(_ question: String) -> Binding<String> {
        Binding(
            get: { controller.baguaRitualSession.brief(for: stage).answer(to: question) },
            set: { controller.setBaguaBriefAnswer($0, question: question, stage: stage) }
        )
    }
}

/// 你的想法：对这一道的任何话
struct BaguaBriefNoteField: View {
    let controller: ScreenplayPlanningController
    let stage: BaguaRitualStage
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("你的想法")
                .interfaceFont(.system(size: 10, weight: .semibold))
                .foregroundColor(BaguaPalette.gold)
            TextField("对这一道的任何想法：想要的人、画面、感觉，或者不想要的", text: noteBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 10))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(2...8)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
                .focused($focused)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { controller.flushBaguaEdits() }
                }
        }
    }

    private var noteBinding: Binding<String> {
        Binding(
            get: { controller.baguaRitualSession.brief(for: stage).note },
            set: { controller.setBaguaBriefNote($0, stage: stage) }
        )
    }
}

/// 让 AI 问几句；按这些推演
struct BaguaBriefActions: View {
    let controller: ScreenplayPlanningController
    let stage: BaguaRitualStage
    let done: Bool
    @Environment(AISettingsStore.self) private var aiSettings

    var body: some View {
        let session = controller.baguaRitualSession
        let asked = !session.brief(for: stage).questions.isEmpty
        let needsEra = stage == .world && !controller.baguaHasWorldFrame
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    controller.flushBaguaEdits()
                    controller.askBeforeBaguaStage(stage, settings: aiSettings)
                } label: {
                    Label(asked ? "再问我几句" : "让 AI 问我几句", systemImage: "questionmark.bubble")
                        .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .disabled(session.isRunning || session.cast == nil)
                .help("按目前推出的卦，问你两三件只有你能定的事；不答也能推")

                Spacer(minLength: 0)

                Button {
                    controller.flushBaguaEdits()
                    controller.runBaguaRitualStage(stage, settings: aiSettings)
                } label: {
                    Label(runTitle, systemImage: done ? "arrow.triangle.2.circlepath" : "arrow.right.circle.fill")
                        .interfaceFont(.system(size: 11, weight: .bold))
                }
                .buttonStyle(.borderedProminent)
                .tint(BaguaPalette.gold)
                .foregroundColor(.black)
                .disabled(session.isRunning || !controller.baguaCanRun(stage))
                .help(needsEra ? "先写下时代与世界" : "你说的会原样用上；你改过的条目重推时留着")
            }
            if needsEra && !done {
                Button("先不立世界，去生旦谱") {
                    session.stage = .personas
                }
                .buttonStyle(.link)
                .interfaceFont(.system(size: 9))
            }
        }
    }

    private var runTitle: String {
        let verb = done ? "按这些重推" : "按这些推演"
        if stage == .episodes {
            return "\(verb)每集梗概（\(controller.baguaEpisodeTotal) 集）"
        }
        return verb + stage.title
    }
}

// MARK: - 一问

/// 一问：题目、说明、几个选项（点一下选中，再点取消）、自己写一句。问卦与问卡共用。
struct BaguaQuestionRow: View {
    let question: String
    var note: String = ""
    let options: [String]
    var placeholder: String = "也可以自己写一句"
    @Binding var answer: String
    var onCommit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(question)
                .interfaceFont(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)

            if !note.isEmpty {
                Text(note)
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
            }

            if !options.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(options, id: \.self) { option in
                        BaguaOptionChip(option: option, selected: answer == option) {
                            answer = answer == option ? "" : option
                            onCommit()
                        }
                    }
                }
            }

            TextField(placeholder, text: $answer, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 10))
                .lineLimit(1...4)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
                .focused($focused)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { onCommit() }
                }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }
}

/// 一个选项：选中时金底黑字
struct BaguaOptionChip: View {
    let option: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(option)
                .interfaceFont(.system(size: 10))
                .foregroundColor(selected ? .black : .white.opacity(0.85))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6).fill(selected ? BaguaPalette.gold : Color.white.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }
}
