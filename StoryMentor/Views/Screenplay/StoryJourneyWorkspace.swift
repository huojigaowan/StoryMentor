import SwiftUI

/// 故事页：左边是你的戏（就是故事本身，随每一回合变长），右边是这一回合。
/// 一回合：AI 问一句真事 → 你答 → 出戏 → 牌摊开 → 你判。
struct StoryJourneyWorkspace: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        VStack(spacing: 0) {
            BaguaFrameSection(controller: controller)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            Divider()
            HStack(spacing: 0) {
                StoryJourneyLine(controller: controller)
                    .frame(width: 290)
                Divider()
                StoryJourneyTurn(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(StoryJourneyPalette.page)
        .onAppear { controller.loadStoryJourneyIfNeeded() }
    }
}

enum StoryJourneyPalette {
    static let page = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let card = Color.white.opacity(0.05)
    static let accent = Color(red: 0.98, green: 0.78, blue: 0.36)
    static let yours = Color(red: 0.50, green: 0.86, blue: 0.62)
    static let dim = Color.white.opacity(0.55)
    static let text = Color.white.opacity(0.9)
}

// MARK: - 左：你的戏

struct StoryJourneyLine: View {
    let controller: ScreenplayPlanningController
    @State private var showsSheet = false

    private var record: StoryJourneyRecord { controller.storyJourney.record }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("你的戏")
                .interfaceFont(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    StoryJourneyStageRow(controller: controller, stage: .who, target: .who,
                                         summary: record.who.map { "\($0.name)：\($0.task)" })
                    StoryJourneyStageRow(controller: controller, stage: .stake, target: .stake,
                                         summary: record.stake?.want)
                    StoryJourneyStageRow(controller: controller, stage: .world, target: .world,
                                         summary: record.world?.rules.first?.rule ?? record.world?.places.first?.name)
                    StoryJourneyPeopleRows(controller: controller)
                    StoryJourneyStepRows(controller: controller)
                    StoryJourneyStageRow(controller: controller, stage: .ending, target: .ending,
                                         summary: record.ending.flatMap { $0.isDrafted ? $0.title : $0.got?.title })
                    if controller.journeyEpisodeTotal > 1 {
                        StoryJourneyEpisodeRows(controller: controller)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            Divider()
            Button {
                showsSheet = true
            } label: {
                Label("全剧一页", systemImage: "doc.plaintext")
                    .interfaceFont(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundColor(StoryJourneyPalette.accent)
            .padding(.vertical, 10)
            .disabled(controller.journeySheet.isEmpty)
            .sheet(isPresented: $showsSheet) { StoryJourneySheet(text: controller.journeySheet) }
        }
    }
}

/// 一行的状态：空心、半、等你判、落定。
struct StoryJourneyStateMark: View {
    let state: StoryJourneyState
    var isCurrent = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(isCurrent ? StoryJourneyPalette.accent : color)
            .frame(width: 12)
            .help(help)
    }

    private var symbol: String {
        if isCurrent { return "play.fill" }
        switch state {
        case .empty: return "circle"
        case .drafted: return "circle.dotted"
        case .shown: return "circle.lefthalf.filled"
        case .settled: return "circle.fill"
        }
    }

    private var color: Color {
        state == .settled ? StoryJourneyPalette.yours : StoryJourneyPalette.dim
    }

    private var help: String {
        switch state {
        case .empty: return "还没出戏"
        case .drafted: return "出了戏，还没摊牌"
        case .shown: return "牌摊开了，等你判"
        case .settled: return "你落定了"
        }
    }
}

struct StoryJourneyStageRow: View {
    let controller: ScreenplayPlanningController
    let stage: StoryJourneyStage
    let target: StoryJourneyTarget
    let summary: String?

    var body: some View {
        let journey = controller.storyJourney
        Button {
            controller.openJourney(target)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    StoryJourneyStateMark(state: journey.record.state(of: target), isCurrent: journey.target == target)
                    Text(stage.title)
                        .interfaceFont(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                }
                if let summary, !summary.isEmpty {
                    Text(summary)
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(StoryJourneyPalette.dim)
                        .lineLimit(2)
                        .padding(.leading, 18)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct StoryJourneyPeopleRows: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: stageState)
                Text(StoryJourneyStage.people.title)
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Menu {
                    ForEach(StoryJourneyBond.allCases) { bond in
                        Button(bond.title) { controller.addJourneyPerson(bond) }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("再立一个人")
            }
            ForEach(journey.record.people) { person in
                let target = StoryJourneyTarget.person(person.id)
                Button {
                    controller.openJourney(target)
                } label: {
                    HStack(spacing: 6) {
                        StoryJourneyStateMark(state: journey.record.state(of: target), isCurrent: journey.target == target)
                        Text(person.name)
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.text)
                        Text(person.bond.title)
                            .interfaceFont(.system(size: 9))
                            .foregroundColor(StoryJourneyPalette.dim)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var stageState: StoryJourneyState {
        let record = controller.storyJourney.record
        if record.people.isEmpty { return .empty }
        return record.people.allSatisfy { record.state(of: .person($0.id)) == .settled } ? .settled : .shown
    }
}

struct StoryJourneyStepRows: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: stageState)
                Text(StoryJourneyStage.steps.title)
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Button {
                    controller.addJourneyStep()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.plain)
                .foregroundColor(StoryJourneyPalette.dim)
                .help("再走一步")
            }
            ForEach(Array(journey.record.steps.enumerated()), id: \.element.id) { index, step in
                let target = StoryJourneyTarget.step(step.id)
                Button {
                    controller.openJourney(target)
                } label: {
                    HStack(spacing: 6) {
                        StoryJourneyStateMark(state: journey.record.state(of: target), isCurrent: journey.target == target)
                        Text("\(index + 1)")
                            .interfaceFont(.system(size: 10, weight: .medium))
                            .foregroundColor(StoryJourneyPalette.dim)
                        StoryJourneyDriftMark(drift: step.drift)
                        Text(step.title.isEmpty ? step.action : step.title)
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if journey.record.steps.count >= 2 {
                StoryJourneyShape(controller: controller)
                    .padding(.leading, 12)
                    .padding(.top, 6)
            }
        }
    }

    private var stageState: StoryJourneyState {
        let record = controller.storyJourney.record
        if record.steps.isEmpty { return .empty }
        return record.steps.allSatisfy { record.state(of: .step($0.id)) == .settled } ? .settled : .shown
    }
}

/// 一集一集：挨着的、演同一步的几集一批，一批一个回合。底下是写入各集大纲。
struct StoryJourneyEpisodeRows: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        let batches = controller.journeyBatches
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: stageState(batches))
                Text(StoryJourneyStage.episodes.title)
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Text("共 \(controller.journeyEpisodeTotal) 集")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(StoryJourneyPalette.dim)
                Spacer(minLength: 0)
            }
            if batches.isEmpty {
                Text("收了场再分集")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.dim)
                    .padding(.leading, 18)
            }
            ForEach(batches, id: \.episodes.lowerBound) { batch in
                Button {
                    controller.openJourney(.episode(batch.episodes.lowerBound))
                } label: {
                    HStack(spacing: 6) {
                        StoryJourneyStateMark(state: controller.journeyBatchState(batch),
                                              isCurrent: controller.journeyBatch == batch)
                        Text(ScreenplayPlanningController.journeyBatchTitle(batch))
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.text)
                        Text(journey.record.episodes.first { $0.episode == batch.episodes.lowerBound }?.title ?? "")
                            .interfaceFont(.system(size: 10))
                            .foregroundColor(StoryJourneyPalette.dim)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !journey.record.episodes.isEmpty {
                Button {
                    controller.adoptJourneyEpisodes()
                } label: {
                    Label("写入各集大纲", systemImage: "square.and.arrow.down.on.square")
                        .interfaceFont(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundColor(StoryJourneyPalette.accent)
                .padding(.leading, 12)
                .padding(.top, 4)
                .help("只改故事页写过、你没动过的大纲卡；你自己的卡不碰。一步可撤销。")
                ForEach(journey.adoptionNotes, id: \.self) { note in
                    Text(note)
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(StoryJourneyPalette.dim)
                        .padding(.leading, 12)
                }
            }
        }
    }

    private func stageState(_ batches: [StoryJourneyAllocation.Batch]) -> StoryJourneyState {
        let states = batches.map(controller.journeyBatchState)
        if states.isEmpty || states.allSatisfy({ $0 == .empty }) { return .empty }
        return states.allSatisfy { $0 == .settled } ? .settled : .shown
    }
}

/// 这部戏的形状：每一步之后他离要的东西有多远。一列是一步，越高越远。
/// 空心的是照 AI 说的近了远了推出来的，点一格就是你自己定的（实心）；再点同一格交还回去。
struct StoryJourneyShape: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let record = controller.storyJourney.record
        let levels = record.distances
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("形状")
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(StoryJourneyPalette.dim)
                Text("上远下近，点一格由你定")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(StoryJourneyPalette.dim.opacity(0.7))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(record.steps.enumerated()), id: \.element.id) { index, step in
                        VStack(spacing: 2) {
                            ForEach((0..<StoryJourneyRecord.distanceLevels).reversed(), id: \.self) { level in
                                Button {
                                    controller.setJourneyDistance(level, step: step.id)
                                } label: {
                                    Circle()
                                        .fill(fill(level: level, at: levels[index], own: step.distance != nil))
                                        .overlay(Circle().strokeBorder(Color.white.opacity(level == levels[index] ? 0.7 : 0.12)))
                                        .frame(width: 9, height: 9)
                                }
                                .buttonStyle(.plain)
                            }
                            Text("\(index + 1)")
                                .interfaceFont(.system(size: 8))
                                .foregroundColor(StoryJourneyPalette.dim)
                        }
                    }
                }
            }
            if record.runsFlat {
                Text("最近四步他一直停在同一格：这条线是平的。")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(BaguaPalette.hook)
            }
        }
    }

    private func fill(level: Int, at current: Int, own: Bool) -> Color {
        guard level == current else { return .clear }
        return own ? StoryJourneyPalette.accent : Color.white.opacity(0.18)
    }
}

/// 这一步之后，离他要的东西近了还是远了。
struct StoryJourneyDriftMark: View {
    let drift: StoryJourneyDrift?

    var body: some View {
        if let drift {
            Image(systemName: drift == .closer ? "arrow.up.right" : "arrow.down.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(drift == .closer ? StoryJourneyPalette.yours : BaguaPalette.hook)
                .help(drift == .closer ? "离他要的近了" : "离他要的远了")
        }
    }
}

struct StoryJourneySheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("全剧一页").font(.headline)
                Spacer()
                Button("拷贝") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button("好") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                Text(text)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 560, height: 620)
    }
}

// MARK: - 右：这一回合

struct StoryJourneyTurn: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        let state = controller.journeyTurnState
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StoryJourneyTurnHeader(controller: controller)
                if journey.target == .ending {
                    StoryJourneyEndingChoice(controller: controller)
                }
                if controller.journeyRival != nil {
                    StoryJourneyChoice(controller: controller)
                } else if state != .empty {
                    StoryJourneyResultCard(controller: controller)
                    if journey.target.stage.isScreened {
                        StoryJourneyCards(controller: controller)
                    }
                    StoryJourneyVerdictBar(controller: controller, state: state)
                }
                StoryJourneyAsk(controller: controller, isRedraw: state != .empty)
                if let error = journey.errorMessage {
                    Text(error)
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(BaguaPalette.hook)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

struct StoryJourneyTurnHeader: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .interfaceFont(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
            Text(journey.target.stage.goal)
                .interfaceFont(.system(size: 12))
                .foregroundColor(StoryJourneyPalette.dim)
            if controller.storyJourney.record.runsTooSmooth, case .step = journey.target,
               journey.record.state(of: journey.target) == .empty {
                Text("他前面三步一路太顺了。这一步会让他丢点什么。")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(BaguaPalette.hook)
            }
        }
    }

    private var title: String {
        let journey = controller.storyJourney
        switch journey.target {
        case .step(let id): return "第 \(controller.journeyStepNumber(id)) 步"
        case .person: return controller.journeyBond.map { "身边的人 · \($0.title)" } ?? "身边的人"
        case .episode: return controller.journeyBatch.map(ScreenplayPlanningController.journeyBatchTitle) ?? "一集一集"
        default: return journey.target.stage.title
        }
    }
}

/// 收场只由作者定：拿到了没有，交出了什么。
struct StoryJourneyEndingChoice: View {
    let controller: ScreenplayPlanningController
    @State private var paid = ""

    var body: some View {
        let ending = controller.storyJourney.record.ending
        VStack(alignment: .leading, spacing: 8) {
            Text("他要的那样东西，最后——")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            HStack(spacing: 8) {
                ForEach(StoryJourneyEnding.Got.allCases) { got in
                    BaguaOptionChip(option: got.title, selected: ending?.got == got) {
                        controller.setJourneyEnding(got: got)
                    }
                }
            }
            TextField("他最后交出了什么？", text: $paid, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 13))
                .foregroundColor(.white)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(StoryJourneyPalette.card))
                .onChange(of: paid) { _, text in controller.setJourneyEnding(paid: text) }
        }
        .onAppear { paid = ending?.paid ?? "" }
    }
}

/// 这一处落出来的戏。
struct StoryJourneyResultCard: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let target = controller.storyJourney.target
        VStack(alignment: .leading, spacing: 8) {
            ForEach(controller.journeyLines(target)) { line in
                StoryJourneyEditableLine(controller: controller, line: line)
            }
            if let from = controller.journeyFrom(target) {
                Text("来自你说的：「\(from)」")
                    .interfaceFont(.system(size: 11, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.yours)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(StoryJourneyPalette.card))
    }
}

/// 一栏字。能改的点进去直接改，离开那一栏就存。
struct StoryJourneyEditableLine: View {
    let controller: ScreenplayPlanningController
    let line: StoryJourneyLineItem
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if !line.label.isEmpty {
                Text(line.label)
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.accent)
                    .frame(width: 58, alignment: .leading)
            }
            if let key = line.key {
                TextField(line.label, text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: line.label.isEmpty ? 15 : 13, weight: line.label.isEmpty ? .bold : .regular))
                    .foregroundColor(line.label.isEmpty ? .white : StoryJourneyPalette.text)
                    .lineSpacing(3)
                    .focused($focused)
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused, text != line.text { controller.editJourneyLine(key, to: text) }
                    }
                    .help("点进去可以直接改")
            } else {
                Text(line.text)
                    .interfaceFont(.system(size: 13))
                    .foregroundColor(StoryJourneyPalette.text)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { text = line.text }
        .onDisappear {
            if let key = line.key, text != line.text { controller.editJourneyLine(key, to: text) }
        }
    }
}

/// 一步戏的两版，走不同的路。作者挑一版，挑中的接着摊牌。
struct StoryJourneyChoice: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 10) {
            Text("两条路，你挑一条")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            HStack(alignment: .top, spacing: 12) {
                if case .step(let id) = journey.target, let first = journey.record.steps.first(where: { $0.id == id }) {
                    StoryJourneyVersionCard(name: "甲", step: first, disabled: journey.isRunning) {
                        controller.chooseJourney(rival: false, settings: aiSettings)
                    }
                }
                if let rival = controller.journeyRival {
                    StoryJourneyVersionCard(name: "乙", step: rival, disabled: journey.isRunning) {
                        controller.chooseJourney(rival: true, settings: aiSettings)
                    }
                }
            }
            Text("两版都不要，就在下面再答一句，重出两版。")
                .interfaceFont(.system(size: 11))
                .foregroundColor(StoryJourneyPalette.dim)
        }
    }
}

struct StoryJourneyVersionCard: View {
    let name: String
    let step: StoryJourneyStep
    let disabled: Bool
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(name)
                    .interfaceFont(.system(size: 11, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(StoryJourneyPalette.accent))
                Text(step.title)
                    .interfaceFont(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }
            Text(step.action)
                .interfaceFont(.system(size: 12))
                .foregroundColor(StoryJourneyPalette.text)
                .lineSpacing(3)
                .textSelection(.enabled)
            Text(step.hook)
                .interfaceFont(.system(size: 11))
                .foregroundColor(StoryJourneyPalette.accent)
            if let from = step.from {
                Text("来自你说的：「\(from)」")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.yours)
            }
            Spacer(minLength: 0)
            Button(action: choose) {
                Text("要这一版")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(StoryJourneyPalette.yours))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(StoryJourneyPalette.card))
    }
}

/// 摊开的牌：观众会怎么猜、局面变了没有、前面有没有来路。只摆出来，不判。
struct StoryJourneyCards: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    /// 翻到第几张。nil 是都翻开了：只有新一轮摊牌到来时才逐张翻，牌不靠动画才看得见。
    @State private var revealed: Int?

    var body: some View {
        let journey = controller.storyJourney
        let target = journey.target
        let screening = journey.record.screenings[target.key]
        let current = screening.flatMap { $0.tested == journey.record.fingerprint(for: target) ? $0 : nil }
        VStack(alignment: .leading, spacing: 8) {
            Text("盲猜观众以为")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            if let current {
                ForEach(Array(current.guesses.enumerated()), id: \.element.id) { index, guess in
                    if index < (revealed ?? .max) {
                        StoryJourneyGuessCard(guess: guess)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                if (revealed ?? .max) >= current.guesses.count {
                    StoryJourneyFacts(screening: current)
                }
            } else if journey.isRunning {
                Text(journey.running ?? "")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.dim)
            } else {
                Button("这一处改过了，再让观众猜一次") { controller.screenJourney(settings: aiSettings) }
                    .buttonStyle(.plain)
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.accent)
            }
        }
        .onChange(of: current?.at) { _, at in
            guard at != nil, let count = current?.guesses.count else { revealed = nil; return }
            revealed = 0
            Task { @MainActor in
                for step in 1...max(1, count) {
                    try? await Task.sleep(for: .milliseconds(320))
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { revealed = step }
                }
                revealed = nil
            }
        }
    }
}

struct StoryJourneyGuessCard: View {
    let guess: StoryJourneyGuess

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(guess.verdict.title)
                .interfaceFont(.system(size: 10, weight: .bold))
                .foregroundColor(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(tint))
                .fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                Text(guess.text)
                    .interfaceFont(.system(size: 12))
                    .foregroundColor(StoryJourneyPalette.text)
                if let overlap = guess.overlap {
                    Text("对上的是：「\(overlap)」")
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(StoryJourneyPalette.dim)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.card))
    }

    private var tint: Color {
        switch guess.verdict {
        case .hit: return BaguaPalette.hook
        case .near: return StoryJourneyPalette.accent
        case .miss: return StoryJourneyPalette.yours
        }
    }
}

/// 对照的人另外看到的几件事。它看得宽，只当参考。
struct StoryJourneyFacts: View {
    let screening: StoryJourneyScreening

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let shifted = screening.shifted {
                Text(shifted ? "它说这一步之后变了：\(screening.shift ?? "")" : "它说这一步之后局面没变：东西换了地方，没有收不回去的事。")
                    .foregroundColor(shifted ? StoryJourneyPalette.dim : BaguaPalette.hook)
            }
            if screening.grounded == false {
                Text("它在前面没找到这一下的来路。").foregroundColor(BaguaPalette.hook)
            } else if let ground = screening.ground {
                Text("前面的来路：「\(ground)」").foregroundColor(StoryJourneyPalette.dim)
            }
            Text("这些只是摆给你看的，AI 判得宽，过不过由你定。")
                .foregroundColor(StoryJourneyPalette.dim.opacity(0.7))
        }
        .interfaceFont(.system(size: 10))
        .padding(.top, 2)
    }
}

/// 作者判：落定，或者往下看「换一个」。
struct StoryJourneyVerdictBar: View {
    let controller: ScreenplayPlanningController
    let state: StoryJourneyState

    var body: some View {
        let journey = controller.storyJourney
        HStack(spacing: 12) {
            if state == .settled {
                Label("你落定了", systemImage: "checkmark.circle.fill")
                    .interfaceFont(.system(size: 12, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.yours)
                Spacer(minLength: 0)
                if case .step = journey.target {
                    Button("再走一步") { controller.addJourneyStep() }
                    Button("去收场") { controller.openJourneyEnding() }
                } else {
                    Button("往下走") { controller.openJourneyFrontier() }
                }
            } else {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { controller.acceptJourney() }
                } label: {
                    Text("就它了，落定")
                        .interfaceFont(.system(size: 13, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(StoryJourneyPalette.yours))
                }
                .buttonStyle(.plain)
                .disabled(journey.isRunning && journey.running != "盲猜观众在猜")
                Text("不满意，就在下面再答一句，换一个。")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.dim)
                Spacer(minLength: 0)
            }
        }
    }
}

/// 问你一句真事，你答，出戏。
struct StoryJourneyAsk: View {
    let controller: ScreenplayPlanningController
    let isRedraw: Bool
    @Environment(AISettingsStore.self) private var aiSettings

    var body: some View {
        @Bindable var journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isRedraw ? "再答一句，换一个" : "先问你一句真事")
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Button("换一问") { controller.swapJourneyQuestions() }
                    .buttonStyle(.plain)
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.accent)
            }
            ForEach(journey.questions, id: \.self) { question in
                StoryJourneyQuestionChip(question: question, selected: journey.chosenQuestion == question) {
                    journey.chosenQuestion = question
                }
            }
            TextField("一两句大白话就行：谁、在哪、做了什么", text: $journey.answer, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 14))
                .foregroundColor(.white)
                .lineLimit(2...6)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.card))
            TextField("或者直接说：我想让他……（可不填）", text: $journey.wish, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 12))
                .foregroundColor(StoryJourneyPalette.text)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.card.opacity(0.6)))
            HStack(spacing: 10) {
                Button {
                    controller.drawJourney(settings: aiSettings)
                } label: {
                    HStack(spacing: 6) {
                        if journey.isRunning { ProgressView().controlSize(.small) }
                        Text(journey.running ?? (isRedraw ? "换一个" : "出戏"))
                            .interfaceFont(.system(size: 13, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(StoryJourneyPalette.accent))
                }
                .buttonStyle(.plain)
                .disabled(journey.isRunning || controller.journeyBlocker != nil)
                .opacity(controller.journeyBlocker == nil ? 1 : 0.4)
                if journey.isRunning {
                    Button("取消") { controller.cancelJourney() }
                        .buttonStyle(.plain)
                        .interfaceFont(.system(size: 12, weight: .medium))
                        .foregroundColor(BaguaPalette.hook)
                        .help("停下这一趟；已经出好的戏留着")
                }
                Text(controller.journeyBlocker ?? "你说的话会随这次请求发给模型。不答也能出，只是那就全是 AI 的。")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(controller.journeyBlocker == nil ? StoryJourneyPalette.dim : BaguaPalette.hook)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.1)))
    }
}

struct StoryJourneyQuestionChip: View {
    let question: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 10))
                    .foregroundColor(selected ? StoryJourneyPalette.accent : StoryJourneyPalette.dim)
                Text(question)
                    .interfaceFont(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundColor(selected ? .white : StoryJourneyPalette.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
import SwiftData

/// 预览用：一部走到第三步的戏，牌已经摊开。
@MainActor
private enum StoryJourneyPreviewRig {
    static func controller(choosing: Bool = false) -> ScreenplayPlanningController? {
        guard let container = try? ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else { return nil }
        let context = container.mainContext
        let project = StoryProject(title: "故事页预览")
        context.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        guard let state = try? ProjectPersistenceStore.screenplayState(for: project, in: context) else { return nil }
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context,
                                              editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        keep = container

        var record = StoryJourneyRecord()
        record.who = StoryJourneyWho(name: "梅素芬", identity: "县纺织厂挡车工，三十四岁", task: "在留岗名单定下来之前，把当年签给弟弟的让岗字据要回来")
        record.stake = StoryJourneyStake(want: "保住工位和那间筒子楼", fear: "母亲知道字是她自己签的", block: "弟弟管着名单", price: "当着全家把字据的来历说破")
        record.world = StoryJourneyWorld(places: [StoryJourneyPlace(name: "细纱车间", detail: "三班倒，说话靠喊")],
                                         rules: [StoryJourneyRule(rule: "一户只能留一个岗", price: "另一个买断回家")])
        record.people = [
            StoryJourneyPerson(name: "梅素林", identity: "弟弟，厂办副主任", bond: .blocks, want: "把自己和妻子都留在名单上", pull: "嘴上叫姐，名单一个字不松"),
            StoryJourneyPerson(name: "老孔", identity: "保全工，她的师傅", bond: .backs, want: "退休前把徒弟的事办了", pull: "不说话，替她把机器停了")
        ]
        record.steps = [
            StoryJourneyStep(title: "饭盒摆在门口", action: "梅素芬把搪瓷饭盒敞着盖摆在厂办门口，连摆五天。", hook: "梅素林哪天才会打开那个抽屉？", drift: .closer),
            StoryJourneyStep(title: "袖口擦三下", action: "梅素林独自回厂办，钢笔在袖口上擦了三下，把姐姐的名字划进了买断栏。", hook: "她什么时候会发现那一笔是弟弟亲手落下的？",
                             drift: .farther, from: "他只在签不想签的东西时这样")
        ]
        for target in [StoryJourneyTarget.who, .stake, .world] + record.people.map({ .person($0.id) }) + [.step(record.steps[0].id)] {
            record.accept(target)
        }
        let current = StoryJourneyTarget.step(record.steps[1].id)
        record.record(StoryJourneyScreening(
            guesses: [
                StoryJourneyGuess(text: "梅素芬当场发现名单被改，姐弟在厂办翻脸。", verdict: .miss),
                StoryJourneyGuess(text: "梅素林瞒着姐姐把她的名字报了上去。", verdict: .hit, overlap: "把姐姐的名字划进了买断栏"),
                StoryJourneyGuess(text: "老孔替她出头，去厂办查档案。", verdict: .near)
            ],
            grounded: true, ground: "弟弟管着名单", shifted: true, shift: "弟弟亲手把她划进了买断", tested: record.fingerprint(for: current)), for: current)
        if choosing {
            record.screenings[current.key] = nil
            record.rivals[current.key] = StoryJourneyStep(
                id: record.steps[1].id, title: "名单贴在食堂", action: "梅素林没划那一笔。他把草表原样贴到了食堂门口，姐姐和他妻子的名字并排，底下写着：一户留一个，本周五前自己报。",
                hook: "周五之前，是姐姐先去报，还是弟媳先去？")
        }
        controller.storyJourney.record = record
        controller.storyJourney.loaded = true
        controller.openJourney(current)
        return controller
    }

    private static var keep: ModelContainer?
}

#Preview("故事页", traits: .fixedLayout(width: 1100, height: 760)) {
    if let controller = StoryJourneyPreviewRig.controller() {
        StoryJourneyWorkspace(controller: controller)
            .environment(AISettingsStore())
    } else {
        Text("预览搭不起来")
    }
}

#Preview("二选一", traits: .fixedLayout(width: 1100, height: 760)) {
    if let controller = StoryJourneyPreviewRig.controller(choosing: true) {
        StoryJourneyWorkspace(controller: controller)
            .environment(AISettingsStore())
    } else {
        Text("预览搭不起来")
    }
}
#endif
